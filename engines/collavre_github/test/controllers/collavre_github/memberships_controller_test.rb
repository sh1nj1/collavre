require_relative "../../test_helper"

module CollavreGithub
  class MembershipsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @owner = create_user(email: "owner@example.org")
      @parent = create_creative(@owner)
      @child = Collavre::Creative.create!(user: @owner, parent: @parent, description: "Child")
      @link = RepositoryLink.create!(creative: @parent, github_account: create_github_account(@owner),
        repository_full_name: "acme/repo", repository_id: 123, owner_delegation_enabled: true)
      @user = create_user(email: "member@example.org")
      @account = create_github_account(@user, login: "member", token: "member-token")
      @share = Collavre::CreativeShare.create!(creative: @parent, user: @user, permission: :write)
      @path = "/github/creatives/#{@child.id}/memberships"
      sign_in_as(@user)
    end

    test "admins see membership immediately after GitHub settings" do
      sign_in_as(@owner)
      get creatives_path(id: @child.id)
      assert_select "#creative-overflow-menu [data-click-target-id-value='github-integration-btn'] + a[href=?]", @path, count: 1
    end

    test "overflow opens inherited memberships without the admin wizard" do
      get creatives_path(id: @child.id)
      assert_select "#creative-overflow-menu [data-click-target-id-value$='-integration-btn']", count: 0
      assert_select "#creative-overflow-menu .creative-overflow-divider + a[href=?]", @path, count: 1
      @account.destroy!
      get @path
      assert_select "form[action='/auth/github'] input[name=membership_creative_id][value=?]", @child.id.to_s
      post @path, params: { link_id: @link.id }
      assert_no_membership
    end

    test "membership actions stay in the dialog and show access errors" do
      get creatives_path(id: @child.id)
      assert_select "#creative-overflow-menu a[data-turbo-frame='github-memberships'][href=?]", @path
      assert_select "dialog#github-memberships-dialog" do
        assert_select "turbo-frame#github-memberships"
        assert_select "header form[method=dialog] button.popup-close-btn[aria-label]", text: "×"
        assert_select ".modal-dialog-footer", count: 0
      end

      headers = { "Turbo-Frame" => "github-memberships" }
      get @path, headers: headers
      assert_select "turbo-frame#github-memberships" do
        assert_select "h1, a", count: 0
        assert_select "form[action=?]", @path
      end
      stub_request(:get, "https://api.github.com/repos/acme/repo").to_return(status: 404)
      post @path, params: { link_id: @link.id }, headers: headers
      follow_redirect! headers: headers
      assert_select "#github-memberships [role=alert]", I18n.t("collavre_github.memberships.denied")
    end

    test "shared links show repositories from the origin hierarchy only" do
      folder = create_creative(@user)
      shell = Collavre::Creative.create!(user: @user, parent: folder, origin: @child)
      RepositoryLink.create!(creative: folder, github_account: @account,
        repository_full_name: "other/placement", repository_id: 456)
      path = "/github/creatives/#{shell.id}/memberships"
      get creatives_path(id: shell.id)
      assert_select "#creative-overflow-menu a[href=?]", path
      get path
      assert_select "#github-memberships section strong", count: 1, text: "acme/repo"
      assert_select "section details", count: 0
    end

    test "join once with personal credentials and leave without changing the webhook owner" do
      original = @link.attributes
      stub_github_repository("acme/repo", id: 123)
      get @path
      assert_select "form[action=?]", @path
      2.times { join }
      assert_requested :get, "https://api.github.com/repos/acme/repo", headers: { "Authorization" => /member-token/ }, times: 2
      assert_equal @account, RepositoryMembership.sole.github_account
      get @path
      assert_select "form[action=?]", "#{@path}/#{@link.id}"
      delete "#{@path}/#{@link.id}"
      assert_response :see_other
      assert_no_membership
      delete "/github/creatives/#{@parent.id}/integration"
      assert_response :forbidden
      assert_equal original, @link.reload.attributes
    end

    test "link admins see names and logins grouped by repository including inherited links" do
      membership = RepositoryMembership.create!(github_repository_link: @link, github_account: @account)
      RepositoryLink.create!(creative: @child, github_account: @link.github_account,
        repository_full_name: "acme/empty", repository_id: 456)
      sign_in_as(@owner)
      get @path
      assert_select "#github-memberships > section", count: 2 do |sections|
        assert_select sections.first, "details p", I18n.t("collavre_github.memberships.empty")
        assert_select sections.last, "details li", "Test User (@member)"
      end
      membership.destroy!
      get @path
      assert_select "section details li", count: 0
    end

    test "child administration does not reveal parent registrations" do
      RepositoryMembership.create!(github_repository_link: @link, github_account: @link.github_account)
      get @path
      assert_select "section details", count: 0
      Collavre::CreativeShare.create!(creative: @child, user: @user, permission: :admin)
      RepositoryLink.create!(creative: @child, github_account: @account,
        repository_full_name: "acme/child", repository_id: 456)
      get @path
      assert_response :success
      assert_select "section details", count: 1
      assert_not_includes response.body, "@#{@link.github_account.login}"
    end

    test "inaccessible and replaced repositories cannot be joined" do
      stub_request(:get, "https://api.github.com/repos/acme/repo").to_return(status: 404)
      post @path, params: { link_id: @link.id }
      assert_no_membership
      stub_github_repository("acme/repo", id: 999)
      post @path, params: { link_id: @link.id }
      assert_no_membership
      @account.update!(token_revoked_at: Time.current)
      post @path, params: { link_id: @link.id }
      assert_no_membership
    end

    test "membership scope excludes unrelated links and requires creative access" do
      other = create_creative(@user)
      post "/github/creatives/#{other.id}/memberships", params: { link_id: @link.id }
      assert_response :not_found
      @share.destroy!
      get @path
      assert_response :forbidden
    end

    test "discussion dispatch uses the member's identity and current target permissions" do
      stub_github_repository("acme/repo", id: 123)
      join
      topic = Collavre::Topic.create!(creative: @child, user: @owner, name: "PR")
      channel = GithubPrChannel.create!(topic: topic, config: { repo_full_name: "acme/repo", pr_number: 7 })
      author = { "id" => @account.github_uid.to_i, "login" => "renamed" }
      resource = { "user" => author, "body" => "Review this" }
      payload = { "action" => "created", "comment" => resource }
      dispatches = []
      Collavre::SystemEvents::Dispatcher.stub(:dispatch, ->(event, *args, **opts) { dispatches << event; [] }) do
        deliver = lambda do
          channel.deliver_event!(event: "pull_request_review_comment", payload: payload)
          @child.comments.order(:id).last.user
        end
        assert_equal @user, deliver.call
        assert_includes dispatches, "comment_created"
        dispatches.clear
        bot = Collavre::Channel.bot_user
        resource["user"] = { "id" => 999, "login" => @account.login }
        assert_equal bot, deliver.call
        assert_equal [ "comment_created" ], dispatches
        dispatches.clear
        resource["user"] = author
        payload["sender"] = { "id" => 123 }
        assert_equal bot, deliver.call
        payload.delete("sender")
        resource["updated_at"] = "later"
        assert_equal bot, deliver.call
        assert_empty dispatches
        resource.delete("updated_at")
        stub_request(:get, "https://api.github.com/repos/acme/repo").to_return(status: 403)
        assert_equal bot, deliver.call
        stub_github_repository("acme/repo", id: 123)
        @share.update!(permission: :read)
        assert_equal bot, deliver.call
        @share.update!(permission: :write)
        @link.destroy!
        assert_empty RepositoryMembership.all
        assert_equal bot, deliver.call
        assert_equal [ "comment_created" ] * 3, dispatches
      end
    end

    test "personal OAuth returns to membership and cannot replace another user's token" do
      @account.destroy!
      owner_account = @link.github_account
      original = owner_account.token
      OmniAuth.config.test_mode = true
      callback_for(owner_account.github_uid)
      assert_equal original, owner_account.reload.token
      assert_nil @user.reload.github_account
      callback_for("81225000")
      assert_redirected_to @path
      assert_equal "81225000", @user.reload.github_account.github_uid
      callback_for("81225001")
      assert_equal "81225000", @user.reload.github_account.github_uid
    ensure
      OmniAuth.config.test_mode = false
      OmniAuth.config.mock_auth[:github] = nil
    end

    private

    def callback_for(uid)
      OmniAuth.config.mock_auth[:github] = OmniAuth::AuthHash.new(
        provider: "github", uid: uid, info: { nickname: "member" }, credentials: { token: "new-token" }
      )
      post "/auth/github", params: { membership_creative_id: @child.id }
      assert_response :redirect
      follow_redirect!
    end

    def join
      post @path, params: { link_id: @link.id }
      assert_response :see_other
    end

    def assert_no_membership
      assert_redirected_to @path
      assert_empty RepositoryMembership.all
    end
  end
end
