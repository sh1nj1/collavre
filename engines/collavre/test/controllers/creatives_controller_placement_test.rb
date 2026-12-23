require "test_helper"

class CreativesControllerPlacementTest < ActionDispatch::IntegrationTest
  setup do
    @victim = users(:one)
    @actor = users(:two)
    @private = Creative.create!(description: "Private notes", user: @victim)
    @mine = Creative.create!(description: "Mine", user: @actor)
    sign_in_as @actor, password: "password"
  end

  test "moving someone else's creative with only parent_id is refused" do
    patch creative_url(@private), params: { creative: { parent_id: @mine.id } }, as: :json

    assert_response :forbidden
    assert_nil @private.reload.parent_id
    assert_not @private.has_permission?(@actor, :read)
  end

  test "moving an own creative under an unwritable parent is refused" do
    CreativeShare.create!(creative: @private, user: @actor, permission: :read)

    patch creative_url(@mine), params: { creative: { parent_id: @private.id } }, as: :json

    assert_response :forbidden
    assert_nil @mine.reload.parent_id
  end

  test "moving an own creative under a writable parent works" do
    CreativeShare.create!(creative: @private, user: @actor, permission: :write)

    patch creative_url(@mine), params: { creative: { parent_id: @private.id } }, as: :json

    assert_response :success
    assert_equal @private.id, @mine.reload.parent_id
  end

  test "an unchanged parent_id is not treated as a move" do
    child = Creative.create!(description: "Shared child", user: @victim, parent: @private)
    CreativeShare.create!(creative: child, user: @actor, permission: :write)

    patch creative_url(child), params: { creative: { parent_id: @private.id, description: "Edited" } }, as: :json

    assert_response :success
    assert_equal "Edited", child.reload.description
  end

  test "a link shell can be moved by the shell owner without write on the origin" do
    CreativeShare.create!(creative: @private, user: @actor, permission: :read)
    shell = Creative.create!(user: @actor, origin: @private)

    patch creative_url(shell), params: { creative: { parent_id: @mine.id } }, as: :json

    assert_response :success
    assert_equal @mine.id, shell.reload.parent_id
  end

  test "someone else's link shell cannot be taken" do
    shell = Creative.create!(user: @victim, origin: @private)

    patch creative_url(shell), params: { creative: { parent_id: @mine.id } }, as: :json

    assert_response :forbidden
    assert_nil shell.reload.parent_id
  end

  test "create refuses unauthorized parent, child and origin ids" do
    [
      { creative: { description: "x", parent_id: @private.id } },
      { creative: { description: "x" }, child_id: @private.id },
      { creative: { origin_id: @private.id } }
    ].each do |params|
      assert_no_difference("Creative.count") { post creatives_url, params: params, as: :json }
      assert_response :forbidden
    end
    assert_nil @private.reload.parent_id
  end

  test "create wraps an own child" do
    post creatives_url, params: { creative: { description: "Wrapper" }, child_id: @mine.id }, as: :json

    assert_response :success
    assert_equal response.parsed_body["id"], @mine.reload.parent_id
  end

  test "create ignores tags whose label the user cannot read" do
    secret = Label.create!(creative: @private, owner: @victim)
    own = Label.create!(creative: @mine, owner: @actor)

    post creatives_url, params: { creative: { description: "Tagged" }, tags: [ secret.id, own.id ] }, as: :json

    assert_response :success
    assert_equal [ own.id ], Creative.find(response.parsed_body["id"]).tags.pluck(:label_id)
  end

  test "index does not reveal the text of unreadable labels" do
    secret = Label.create!(creative: @private, owner: @victim)

    get creatives_url, params: { tags: [ secret.id ] }
    assert_response :success
    assert_not_includes response.body, "Private notes"

    delete session_url
    get creatives_url, params: { tags: [ secret.id ] }
    assert_not_includes response.body, "Private notes"
  end

  test "new AI agent form names the creative only for its admins" do
    get new_ai_users_url, params: { creative_id: @private.id }
    assert_response :success
    assert_not_includes response.body, "Private notes"

    get new_ai_users_url, params: { creative_id: @mine.id }
    assert_includes response.body, @mine.description
  end

  test "adding at the top level leaves other users' roots alone" do
    other_roots = 3.times.map { |i| Creative.create!(description: "Other #{i}", user: @victim, sequence: 5) }
    anchor = Creative.create!(description: "Anchor", user: @actor, sequence: 9)

    post creatives_url, params: { creative: { description: "Next" }, after_id: anchor.id }, as: :json

    assert_response :success
    created = Creative.find(response.parsed_body["id"])
    assert_equal anchor.reload.sequence + 1, created.sequence
    assert_equal [ 5, 5, 5 ], other_roots.map { |root| root.reload.sequence }
  end

  test "metadata without a JSON string is a client error" do
    [ {}, { data: { a: 1 } } ].each do |params|
      patch update_metadata_creative_url(@mine), params: params, as: :json
      assert_response :unprocessable_entity
    end
  end

  test "importing under a missing parent does not create roots" do
    file = Rack::Test::UploadedFile.new(StringIO.new("# Title"), "text/markdown", original_filename: "a.md")

    assert_no_difference("Creative.count") do
      post collavre.creative_imports_path, params: { markdown: file, parent_id: 0 }
    end
    assert_response :not_found
  end

  test "deleting an unknown attachment is not found" do
    delete collavre.attachment_path("bogus")
    assert_response :not_found
  end
end
