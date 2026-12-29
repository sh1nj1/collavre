require "test_helper"

class CreativeDeleteMenuTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @user.update!(creative_workspace_enabled: true)
    sign_in_as(@user, password: "password")
    @parent = Creative.create!(user: @user, description: "Delete menu parent")
    @creative = Creative.create!(user: @user, parent: @parent, description: "Delete menu target")
    @child = Creative.create!(user: @user, parent: @creative, description: "Child")
  end

  test "menu targets the current creative with localized confirmation in full and frame views" do
    %w[en ko].each do |locale|
      @user.update!(locale: locale)
      [ {}, { "Turbo-Frame" => "creative-workspace-content" } ].each do |headers|
        get creatives_path(id: @creative.id), headers: headers

        assert_response :success
        assert_select "#inline-delete[data-remove-link-label=?][data-remove-link-confirm=?]",
          I18n.t("collavre.creatives.index.remove_link", locale: locale),
          I18n.t("collavre.creatives.index.are_you_sure_remove_link", locale: locale)
        assert_select "#inline-delete[data-failure-message=?]", I18n.t("collavre.creatives.index.delete_failed", locale: locale)
        assert_select "#delete-selection-btn[data-failure-message=?]", I18n.t("collavre.creatives.index.delete_selection_failed", locale: locale)
        assert_select "#comments-popup[data-convert-error-text=?]", I18n.t("collavre.comments.convert_error", locale: locale) if headers.empty?
        # Deleting renders the parent into the center frame, so the sidebar tree
        # is not reloaded and only drops the deleted node.
        assert_select "#creative-overflow-menu form[action=?][data-turbo-frame='creative-workspace-content']" \
                      "[data-turbo-action='advance']", creative_path(@creative) do
          assert_select "[name='_method'][value='delete']"
          assert_select "[name='delete_with_children'][value='true']"
          assert_select "[name='background'][value='true']"
          assert_select "#delete-current-creative-btn", text: I18n.t("collavre.creatives.index.delete", locale: locale)
        end
        assert_select "#creative-overflow-menu form[data-turbo-confirm=?]",
          I18n.t("collavre.creatives.index.are_you_sure_delete_with_children", locale: locale)
      end
    end
  end

  test "menu replaces the whole page outside the workspace" do
    @user.update!(creative_workspace_enabled: false)

    get creatives_path(id: @creative.id)

    assert_response :success
    assert_select "#creative-overflow-menu form[action=?][data-turbo-frame='_top']", creative_path(@creative)
    assert_select "#creative-overflow-menu form[data-turbo-confirm=?]",
      I18n.t("collavre.creatives.index.are_you_sure_delete_with_children")
  end

  teardown do
    ActiveJob::Base.queue_adapter = @original_adapter if @original_adapter
  end

  test "inline recursive delete acknowledges the queue before removing anything" do
    @original_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    assert_enqueued_with(job: Collavre::CreativeSubtreeDestroyJob, args: [ @creative.id, @user.id ]) do
      delete creative_path(@creative), params: { delete_with_children: "true", background: "true" },
        headers: { "Accept" => "application/json" }
    end

    assert_response :accepted
    assert_nil response.headers["X-Destroyed-Creative-Ids"]
    assert Creative.exists?(@child.id)
    broadcasts = []
    Turbo::StreamsChannel.stub(:broadcast_action_to, ->(*, **options) { broadcasts << options }) do
      perform_enqueued_jobs(only: Collavre::CreativeSubtreeDestroyJob)
    end
    result = broadcasts.find { |entry| entry[:action] == :creative_subtree_result }
    payload = JSON.parse(result.fetch(:attributes).fetch(:data))
    assert_predicate response.headers["X-Subtree-Job"], :present?
    assert_equal response.headers["X-Subtree-Job"], payload["job_id"]
    assert_equal [ { "id" => @parent.id, "progress" => @parent.reload.progress } ],
      payload["ancestors"].map { |ancestor| ancestor.slice("id", "progress") }
    assert_not Creative.exists?(@creative.id)
    assert_not Creative.exists?(@child.id)
  end

  test "the outcome turns an emptied parent into a toggle and keeps a rollup that still has children" do
    grandparent = Creative.create!(user: @user, description: "Delete menu grandparent")
    @parent.update!(parent: grandparent)
    job = Collavre::CreativeSubtreeDestroyJob.new(@creative.id, @user.id)
    job.perform_now

    controls = job.class.outcome(@user, job.job_id)[:ancestors].to_h { |ancestor| [ ancestor[:id], ancestor[:progress_html] ] }
    assert_includes controls.fetch(@parent.id), "data-progress-toggle"
    assert_not_includes controls.fetch(grandparent.id), "data-progress-toggle"
  end

  test "the outcome includes readable parents that lost a link to anything in the deleted subtree" do
    branch = Creative.create!(user: @user, description: "Other branch")
    link_parents = [ @creative, @child ].map do |origin|
      Creative.create!(user: @user, parent: branch, description: "Link parent").tap do |parent|
        Creative.create!(user: @user, parent: parent, origin: origin)
      end
    end
    private_parent = Creative.create!(user: users(:two), description: "Private link parent")
    Creative.create!(user: users(:two), parent: private_parent, origin: @creative)
    job = Collavre::CreativeSubtreeDestroyJob.new(@creative.id, @user.id)
    job.perform_now

    controls = job.class.outcome(@user, job.job_id)[:ancestors].to_h { |ancestor| [ ancestor[:id], ancestor[:progress_html] ] }
    assert_equal [ @parent, branch, *link_parents ].map(&:id).sort, controls.keys.sort
    link_parents.each { |parent| assert_includes controls.fetch(parent.id), "data-progress-toggle" }
    assert_not_includes controls.fetch(branch.id), "data-progress-toggle"
  end

  test "the outcome follows progress through links to surviving ancestors, including a cycle" do
    @child.update!(progress: 1)
    Creative.create!(user: @user, parent: @parent, description: "Unfinished sibling")
    middle, top = [ "Middle branch", "Top branch" ].map { |name| Creative.create!(user: @user, description: name) }
    link = Creative.create!(user: @user, parent: middle, origin: @parent)
    Creative.create!(user: @user, parent: top, origin: middle)
    Creative.create!(user: @user, parent: @parent, origin: top)
    chain = Creative.create!(user: @user, description: "Chained branch")
    chained_link = Creative.create!(user: @user, parent: chain, origin: link)
    private_branch = Creative.create!(user: users(:two), description: "Private branch")
    Creative.create!(user: users(:two), parent: private_branch, origin: @parent)
    job = Collavre::CreativeSubtreeDestroyJob.new(@creative.id, @user.id)
    job.perform_now

    progress = job.class.outcome(@user, job.job_id)[:ancestors].to_h { |ancestor| [ ancestor[:id], ancestor[:progress] ] }
    # A link has its own entry only when another link names it as the origin.
    assert_equal [ @parent, middle, top, link, chain ].to_h { |creative| [ creative.id, creative.reload.progress ] }, progress
    assert_not_includes progress, chained_link.id
  end

  test "the outcome keeps the rollup of a linked ancestor whose origin still has children" do
    Creative.create!(user: @user, parent: @parent, description: "Unfinished sibling")
    link = Creative.create!(user: @user, origin: @parent)
    Creative.create!(user: @user, origin: link)
    job = Collavre::CreativeSubtreeDestroyJob.new(@creative.id, @user.id)
    job.perform_now

    controls = job.class.outcome(@user, job.job_id)[:ancestors].to_h { |ancestor| [ ancestor[:id], ancestor[:progress_html] ] }
    assert_equal [ @parent.id, link.id ].sort, controls.keys.sort
    controls.each_value { |control| assert_not_includes control, "data-progress-toggle" }
  end

  test "menu renders the parent with only the pending root while deletion is queued" do
    @original_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    assert_enqueued_with(job: Collavre::CreativeSubtreeDestroyJob) do
      delete creative_path(@creative), params: { delete_with_children: true, background: true },
        headers: { "Turbo-Frame" => "creative-workspace-content" }
    end

    assert_redirected_to creatives_path(id: @parent.id)
    assert Creative.exists?(@creative.id)
    follow_redirect! headers: { "Turbo-Frame" => "creative-workspace-content" }
    assert_select "#creatives[data-pending-subtree-id=?][data-pending-subtree-job]", @creative.id.to_s
    assert_select "template[data-destroyed-creative-ids]", count: 0
  end

  test "a refused root rolls back partial deletion and reports failure" do
    child = @child
    service = Object.new
    service.define_singleton_method(:call) do
      child.destroy!
      [ child.id ]
    end
    broadcasts = []
    Collavre::Creatives::DestroyService.stub(:new, ->(*) { service }) do
      Turbo::StreamsChannel.stub(:broadcast_action_to, ->(*, **options) { broadcasts << options }) do
        Collavre::CreativeSubtreeDestroyJob.perform_now(@creative.id, @user.id)
      end
    end
    assert Creative.exists?(@child.id)
    assert_empty JSON.parse(broadcasts.last[:attributes][:data])["ids"]
  end

  test "a delete that cannot be queued reports failure and removes nothing" do
    Collavre::CreativeSubtreeDestroyJob.stub(:perform_later, false) do
      params = { delete_with_children: "true", background: "true" }
      delete creative_path(@creative), params: params, headers: { "Accept" => "application/json" }
      assert_response :service_unavailable

      delete creative_path(@creative), params: params
      assert_redirected_to creative_path(@creative)
      assert_equal I18n.t("collavre.creatives.index.delete_failed"), flash[:alert]
    end
    assert Creative.exists?(@child.id)
  end

  test "a delete that raises reports failure before the error propagates" do
    job = Collavre::CreativeSubtreeDestroyJob.new(@creative.id, @user.id)
    Collavre::Creatives::DestroyService.stub(:new, ->(**) { raise ArgumentError, "broken" }) do
      assert_raises(ArgumentError) { job.perform(@creative.id, @user.id) }
    end
    assert_empty job.class.outcome(@user, job.job_id)[:ids]
    assert Creative.exists?(@creative.id)
  end

  test "a retry after the broadcast failed sends the stored outcome again" do
    link = Creative.create!(user: @user, parent: @parent, origin: @creative)
    job = Collavre::CreativeSubtreeDestroyJob.new(@creative.id, @user.id)
    fail_result = ->(*, **options) { raise IOError, "cable down" if options[:action] == :creative_subtree_result }
    Turbo::StreamsChannel.stub(:broadcast_action_to, fail_result) do
      assert_raises(IOError) { job.perform(@creative.id, @user.id) }
    end
    assert_not Creative.exists?(@creative.id)
    stored = job.class.outcome(@user, job.job_id)
    assert_equal [ @creative.id, @child.id, link.id ].sort, stored[:ids].sort

    broadcasts = []
    Turbo::StreamsChannel.stub(:broadcast_action_to, ->(*, **options) { broadcasts << options }) do
      job.perform(@creative.id, @user.id)
    end

    assert_equal stored, job.class.outcome(@user, job.job_id)
    assert_equal stored[:ids], JSON.parse(broadcasts.sole[:attributes][:data])["ids"]
  end

  test "a retry after a failed delete deletes instead of repeating the failure" do
    job = Collavre::CreativeSubtreeDestroyJob.new(@creative.id, @user.id)
    Collavre::Creatives::DestroyService.stub(:new, ->(**) { raise ArgumentError, "broken" }) do
      assert_raises(ArgumentError) { job.perform(@creative.id, @user.id) }
    end
    job.perform(@creative.id, @user.id)

    assert_not Creative.exists?(@creative.id)
    assert_includes job.class.outcome(@user, job.job_id)[:ids], @creative.id
  end

  test "an outcome missed on the stream can be read back by the user who asked for the delete" do
    @original_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    delete creative_path(@creative), params: { delete_with_children: "true", background: "true" },
      headers: { "Accept" => "application/json" }
    outcome_path = "/creatives/subtree_deletions/#{response.headers["X-Subtree-Job"]}"

    get outcome_path, as: :json
    assert_response :no_content

    readable_at_broadcast = nil
    job_id = File.basename(outcome_path)
    refusal = Object.new
    refusal.define_singleton_method(:call) { [] }
    record = lambda do |*, **options|
      next unless options[:action] == :creative_subtree_result
      readable_at_broadcast = Collavre::CreativeSubtreeDestroyJob.outcome(@user, job_id)
    end
    Collavre::Creatives::DestroyService.stub(:new, ->(*) { refusal }) do
      Turbo::StreamsChannel.stub(:broadcast_action_to, record) do
        perform_enqueued_jobs(only: Collavre::CreativeSubtreeDestroyJob)
      end
    end

    assert_not_nil readable_at_broadcast
    get outcome_path, as: :json
    assert_response :success
    assert_equal({ "id" => @creative.id, "ids" => [], "job_id" => job_id }, response.parsed_body.slice("id", "ids", "job_id"))
    assert Creative.exists?(@creative.id)

    sign_in_as(users(:two), password: "password")
    get outcome_path, as: :json
    assert_response :no_content
  end

  test "an outcome read back later reports ancestors as they are now" do
    grandparent = Creative.create!(user: @user, description: "Delete menu grandparent")
    @parent.update!(parent: grandparent)
    unshared = Creative.create!(user: users(:two), description: "Unshared link parent")
    share = CreativeShare.create!(creative: unshared, user: @user, permission: :read)
    Creative.create!(user: users(:two), parent: unshared, origin: @creative)
    job = Collavre::CreativeSubtreeDestroyJob.new(@creative.id, @user.id)
    job.perform_now
    assert_includes job.class.outcome(@user, job.job_id)[:ancestors].pluck(:id), unshared.id

    Creative.create!(user: @user, parent: @parent, description: "Added while offline", progress: 1)
    share.destroy!
    get "/creatives/subtree_deletions/#{job.job_id}", as: :json

    assert_response :success
    ancestors = response.parsed_body["ancestors"].index_by { |ancestor| ancestor["id"] }
    assert_equal [ @parent.id, grandparent.id ].sort, ancestors.keys.sort
    assert_equal 1, ancestors[@parent.id]["progress"]
    assert_not_includes ancestors[@parent.id]["progress_html"], "data-progress-toggle"
  end

  test "worker checks current permissions before deleting and tolerates a repeated delivery" do
    job = Collavre::CreativeSubtreeDestroyJob
    job.perform_now(@creative.id, users(:two).id)
    assert Creative.exists?(@child.id)
    2.times { job.perform_now(@creative.id, @user.id) }
    assert_not Creative.exists?(@child.id)
  end

  test "workspace deletion submitted into the center frame renders the parent there" do
    delete creative_path(@creative), params: { delete_with_children: true },
      headers: { "Turbo-Frame" => "creative-workspace-content" }

    assert_redirected_to creatives_path(id: @parent.id)
    assert_not Creative.exists?(@creative.id)
    assert_not Creative.exists?(@child.id)

    follow_redirect! headers: { "Turbo-Frame" => "creative-workspace-content" }
    assert_response :success
    assert_select "turbo-frame#creative-workspace-content [data-workspace-navigation-state][data-creative-id=?]",
      @parent.id.to_s
    # The confirmed delete tells the sidebar exactly which nodes went away, once.
    assert_select "turbo-frame#creative-workspace-content > template[data-destroyed-creative-ids=?]",
      [ @creative.id, @child.id ].join(",")
    get creatives_path(id: @parent.id), headers: { "Turbo-Frame" => "creative-workspace-content" }
    assert_select "template[data-destroyed-creative-ids]", count: 0
  end

  test "deleting an origin reports the links elsewhere in the tree that went with it" do
    other_parent = Creative.create!(user: @user, description: "Other branch")
    link = Creative.create!(user: @user, parent: other_parent, origin: @creative)

    delete creative_path(@creative), params: { delete_with_children: true }

    assert_equal [ @creative.id, @child.id, link.id ].sort, flash[:destroyed_creative_ids].split(",").map(&:to_i).sort
    assert_not Creative.exists?(link.id)
  end

  test "a refused delete reports nothing as destroyed" do
    shared = Creative.create!(user: users(:two), description: "Shared")
    CreativeShare.create!(creative: shared, user: @user, permission: :read)

    delete creative_path(shared), headers: { "Turbo-Frame" => "creative-workspace-content" }

    assert_redirected_to creative_path(shared)
    assert_nil flash[:destroyed_creative_ids]
    delete creative_path(shared), headers: { "Accept" => "application/json" }
    assert_nil response.headers["X-Destroyed-Creative-Ids"]
  end

  test "non workspace pages do not render the destroyed marker" do
    @user.update!(creative_workspace_enabled: false)
    delete creative_path(@creative), params: { delete_with_children: true }
    follow_redirect!
    assert_select "template[data-destroyed-creative-ids]", count: 0
  end

  test "menu is hidden at root and for missing or inaccessible creatives" do
    private_creative = Creative.create!(user: users(:two), description: "Private")
    [ nil, private_creative.id, Creative.maximum(:id) + 1000 ].each do |id|
      get creatives_path(id: id)
      assert_response :success
      assert_select "#delete-current-creative-btn", count: 0
    end
  end

  test "non admin shares cannot see the menu or delete the creative" do
    %w[read feedback write].each do |permission|
      shared = Creative.create!(user: users(:two), description: "Shared")
      CreativeShare.create!(creative: shared, user: @user, permission: permission)
      get creatives_path(id: shared.id)
      assert_response :success
      assert_select "#delete-current-creative-btn", count: 0
      assert_no_difference "Creative.count" do
        delete creative_path(shared)
      end
      assert_redirected_to creative_path(shared)
    end
  end

  test "HTML deletion preserves children and redirects to the parent" do
    delete creative_path(@creative), headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }

    assert_response :see_other
    assert_redirected_to creatives_path(id: @parent.id)
    assert_not Creative.exists?(@creative.id)
    assert_equal @parent, @child.reload.parent
  end

  test "menu deletion removes the creative and all its descendants" do
    grandchild = Creative.create!(user: @user, parent: @child, description: "Grandchild")

    delete creative_path(@creative), params: { delete_with_children: true },
      headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }

    assert_response :see_other
    assert_redirected_to creatives_path(id: @parent.id)
    assert_not Creative.exists?(@creative.id)
    assert_not Creative.exists?(@child.id)
    assert_not Creative.exists?(grandchild.id)
    assert Creative.exists?(@parent.id)
  end

  test "menu deletion of a linked creative keeps the origin and its children" do
    link = Creative.create!(user: @user, parent: @parent, origin: @creative)

    delete creative_path(link), params: { delete_with_children: true }

    assert_redirected_to creatives_path(id: @parent.id)
    assert_not Creative.exists?(link.id)
    assert Creative.exists?(@creative.id)
    assert Creative.exists?(@child.id)
  end

  test "owned public read links show localized removal in full and frame menus" do
    origin = Creative.create!(user: users(:two), description: "Public origin")
    CreativeShare.create!(creative: origin, permission: :read)
    link = Creative.create!(user: @user, parent: @parent, origin: origin)
    assert_not link.has_permission?(@user, :write)

    %w[en ko].each do |locale|
      @user.update!(locale: locale)
      [ {}, { "Turbo-Frame" => "creative-workspace-content" } ].each do |headers|
        get creatives_path(id: link.id), headers: headers
        assert_response :success
        assert_select "#inline-delete[data-remove-link-label=?][data-remove-link-confirm=?]",
          I18n.t("collavre.creatives.index.remove_link", locale: locale),
          I18n.t("collavre.creatives.index.are_you_sure_remove_link", locale: locale)
        assert_select "#creative-overflow-menu form[action=?][data-turbo-confirm=?]", creative_path(link),
          I18n.t("collavre.creatives.index.are_you_sure_remove_link", locale: locale) do
          assert_select "#delete-current-creative-btn", text: I18n.t("collavre.creatives.index.remove_link", locale: locale)
        end
      end
    end
  end

  test "owned links can be removed with either deletion option without affecting the origin tree or other links" do
    origin = Creative.create!(user: users(:two), description: "Public origin")
    child = Creative.create!(user: users(:two), parent: origin, description: "Origin child")
    CreativeShare.create!(creative: origin, permission: :read)
    other_link = Creative.create!(user: users(:two), origin: origin)

    [ nil, true ].each do |recursive|
      link = Creative.create!(user: @user, parent: @parent, origin: origin)
      downstream = Creative.create!(user: users(:two), origin: link)
      delete creative_path(link), params: { delete_with_children: recursive }, headers: { "Accept" => "application/json" }
      assert_response :no_content
      assert_not Creative.exists?(link.id)
      assert Creative.exists?(origin.id)
      assert_equal origin.id, child.reload.parent_id
      assert Creative.exists?(other_link.id)
      assert_equal origin.id, downstream.reload.origin_id
      assert_equal users(:two).id, downstream.user_id
      assert downstream.has_permission?(@user, :read)
      assert_not downstream.destroyable_by?(@user)
    end

    [ origin, other_link ].each do |target|
      assert_no_difference "Creative.count" do
        delete creative_path(target), params: { delete_with_children: true }
      end
      assert_redirected_to creative_path(target)
    end
    get creatives_path(id: other_link.id)
    assert_select "#delete-current-creative-btn", count: 0
  end

  test "owned link removal remains available after origin sharing is revoked" do
    origin = Creative.create!(user: users(:two), description: "Private origin")
    link = Creative.create!(user: @user, parent: @parent, origin: origin)
    assert_not link.has_permission?(@user, :read)

    delete creative_path(link)

    assert_redirected_to creatives_path(id: @parent.id)
    assert_not Creative.exists?(link.id)
    assert Creative.exists?(origin.id)
  end

  test "revoked root links expose removal without disclosing origin content in full and frame views" do
    origin = Creative.create!(user: users(:two), description: "Secret revoked origin")
    child = Creative.create!(user: users(:two), parent: origin, description: "Secret revoked child")
    link = Creative.create!(user: @user, origin: origin)
    other_link = Creative.create!(user: users(:two), origin: origin)
    assert_not link.has_permission?(@user, :read)

    %w[en ko].each do |locale|
      @user.update!(locale: locale)
      [ {}, { "Turbo-Frame" => "creative-workspace-content" } ].each do |headers|
        get creatives_path(id: link.id), headers: headers
        assert_response :success
        assert_select "#creative-overflow-menu form[action=?][data-turbo-confirm=?]", creative_path(link),
          I18n.t("collavre.creatives.index.are_you_sure_remove_link", locale: locale) do
          assert_select "#delete-current-creative-btn", text: I18n.t("collavre.creatives.index.remove_link", locale: locale)
        end
        assert_not_includes response.body, origin.description
        assert_not_includes response.body, child.description
        assert_select "#share-creative-btn", count: 0
        get creatives_path(id: other_link.id), headers: headers
        assert_select "#delete-current-creative-btn", count: 0
      end
    end

    delete creative_path(link), params: { delete_with_children: true }
    assert_redirected_to creatives_path
    assert_not Creative.exists?(link.id)
    assert Creative.exists?(origin.id)
    assert Creative.exists?(child.id)
    assert Creative.exists?(other_link.id)
  end

  test "nested admin deletion redirects to root when the parent is private" do
    parent = Creative.create!(user: users(:two), description: "Private parent")
    target = Creative.create!(user: users(:two), parent: parent, description: "Shared target")
    CreativeShare.create!(creative: target, user: @user, permission: :admin)
    assert target.has_permission?(@user, :admin)
    assert_not parent.has_permission?(@user, :read)

    delete creative_path(target), headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }

    assert_response :see_other
    assert_redirected_to creatives_path
    assert_not Creative.exists?(target.id)
    follow_redirect!
    assert_response :success
  end

  test "nested admin deletion redirects to a parent with read permission" do
    parent = Creative.create!(user: users(:two), description: "Readable parent")
    target = Creative.create!(user: users(:two), parent: parent, description: "Shared target")
    CreativeShare.create!(creative: parent, user: @user, permission: :read)
    CreativeShare.create!(creative: target, user: @user, permission: :admin)
    assert target.has_permission?(@user, :admin)
    assert parent.has_permission?(@user, :read)

    delete creative_path(target)

    assert_response :see_other
    assert_redirected_to creatives_path(id: parent.id)
    assert_not Creative.exists?(target.id)
  end

  test "root deletion redirects to the root list" do
    delete creative_path(@parent)

    assert_response :see_other
    assert_redirected_to creatives_path
    assert_nil @creative.reload.parent_id
  end

  test "JSON deletion retains the no content response" do
    delete creative_path(@creative), headers: { "Accept" => "application/json" }

    assert_response :no_content
    assert_nil response.headers["Location"]
    assert_equal @creative.id.to_s, response.headers["X-Destroyed-Creative-Ids"]
    assert_not Creative.exists?(@creative.id)
    assert_equal @parent, @child.reload.parent
  end

  test "deleting a linked creative leaves its origin intact" do
    link = Creative.create!(user: @user, parent: @parent, origin: @creative)
    delete creative_path(link)

    assert_redirected_to creatives_path(id: @parent.id)
    assert_not Creative.exists?(link.id)
    assert Creative.exists?(@creative.id)
  end

  test "a delete too large for the cookie flash asks the sidebar to refetch" do
    limit = Collavre::CreativeDestroyable::FLASHED_DESTROYED_IDS_LIMIT
    (limit + 1).times { |i| Creative.create!(user: @user, parent: @creative, description: "Bulk #{i}") }

    delete creative_path(@creative), params: { delete_with_children: true },
                                     headers: { "Turbo-Frame" => "creative-workspace-content" }

    assert_equal "refresh", flash[:destroyed_creative_ids]
    follow_redirect! headers: { "Turbo-Frame" => "creative-workspace-content" }
    assert_select "template[data-destroyed-creative-ids='refresh']"
  end
end
