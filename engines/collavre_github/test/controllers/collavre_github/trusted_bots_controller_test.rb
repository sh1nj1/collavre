require_relative "../../test_helper"

module CollavreGithub
  class TrustedBotsControllerTest < ActionDispatch::IntegrationTest
    BOT = "chatgpt-codex-connector[bot]".freeze

    setup do
      @owner = create_user(email: "owner@example.org")
      @parent = create_creative(@owner)
      @child = Collavre::Creative.create!(user: @owner, parent: @parent, description: "Child")
      @link = RepositoryLink.create!(creative: @parent, github_account: create_github_account(@owner),
        repository_full_name: "acme/repo", repository_id: 123)
      @member = create_user(email: "member@example.org")
      Collavre::CreativeShare.create!(creative: @parent, user: @member, permission: :write)
      @path = "/github/creatives/#{@child.id}/trusted_bots"
      @memberships_path = "/github/creatives/#{@child.id}/memberships"
      sign_in_as(@owner)
    end

    test "a link admin adds and removes a trusted bot from the membership dialog" do
      post @path, params: { link_id: @link.id, login: "@ChatGPT-Codex-Connector" }
      assert_redirected_to @memberships_path
      assert_response :see_other
      assert_equal [ BOT ], @link.reload.trusted_bot_logins

      get @memberships_path
      assert_select "section details.trusted-bots summary", I18n.t("collavre_github.memberships.trusted_bots.title", count: 1)
      assert_select "section details.trusted-bots li span", "@#{BOT}"
      assert_select "form[action=?] input[name=login]", @path
      assert_select "form[action=?] input[name=login][value=?]", "#{@path}/#{@link.id}", BOT

      delete "#{@path}/#{@link.id}", params: { login: BOT }
      assert_redirected_to @memberships_path
      assert_empty @link.reload.trusted_bot_logins
    end

    test "an invalid login or a full list is refused with an alert" do
      post @path, params: { link_id: @link.id, login: "not a bot!" }
      assert_equal I18n.t("collavre_github.memberships.trusted_bots.invalid"), flash[:alert]
      assert_empty @link.reload.trusted_bot_logins

      @link.update!(trusted_bot_logins: Array.new(RepositoryLink::MAX_TRUSTED_BOTS) { |i| "bot-#{i}[bot]" })
      post @path, params: { link_id: @link.id, login: BOT }
      assert_equal I18n.t("collavre_github.memberships.trusted_bots.invalid"), flash[:alert]
      assert_not_includes @link.reload.trusted_bot_logins, BOT
      get @memberships_path
      post @path, params: { link_id: @link.id, login: "bot-0" }
      assert_nil flash[:alert]
    end

    test "only the link creative's admins manage trusted bots" do
      sign_in_as(@member)
      get @memberships_path
      assert_select "form[action=?]", @path, count: 0
      post @path, params: { link_id: @link.id, login: BOT }
      assert_response :forbidden
      @link.update!(trusted_bot_logins: [ BOT ])
      delete "#{@path}/#{@link.id}", params: { login: BOT }
      assert_response :forbidden
      assert_equal [ BOT ], @link.reload.trusted_bot_logins

      other = create_creative(@member)
      post "/github/creatives/#{other.id}/trusted_bots", params: { link_id: @link.id, login: BOT }
      assert_response :not_found
    end

    test "a trusted bot's PR comment is dispatched under the channel's name" do
      topic = Collavre::Topic.create!(creative: @child, user: @owner, name: "PR")
      channel = GithubPrChannel.create!(topic: topic, config: { repo_full_name: "Acme/Repo", pr_number: 7 })
      resource = { "user" => { "id" => 99, "login" => BOT, "type" => "Bot" }, "body" => "P1: fix this" }
      payload = { "action" => "created", "comment" => resource }
      dispatches = []
      Collavre::SystemEvents::Dispatcher.stub(:dispatch, ->(event, context, *) { dispatches << [ event, context ]; [] }) do
        deliver = lambda do
          dispatches.clear
          channel.deliver_event!(event: "pull_request_review_comment", payload: payload)
          assert_equal Collavre::Channel.bot_user, @child.comments.order(:id).last.user
          dispatches.map(&:first).include?("comment_created")
        end
        assert_not deliver.call, "an unlisted bot must not reach the AI"

        @link.trust_bot!(BOT)
        assert deliver.call
        assert_equal true, dispatches.find { |event, _| event == "comment_created" }.last.dig(:comment, :always_route)

        resource["user"]["type"] = "User"
        assert_not deliver.call, "a person cannot use a trusted bot login"
        resource["user"]["type"] = "Bot"
        payload["sender"] = { "id" => 1 }
        assert_not deliver.call
        payload.delete("sender")
        resource["updated_at"] = "later"
        assert_not deliver.call
        resource.delete("updated_at")
        resource["user"] = nil
        assert_not deliver.call
        resource["user"] = { "id" => 99, "login" => BOT, "type" => "Bot" }
        @link.untrust_bot!(BOT)
        assert_not deliver.call
      end
    end

    test "merging duplicate links keeps both trusted bot lists" do
      @link.update!(trusted_bot_logins: [ "b[bot]" ])
      duplicate = RepositoryLink.create!(creative: @child, github_account: @link.github_account,
        repository_full_name: "acme/repo", repository_id: 123, trusted_bot_logins: [ "a[bot]", "b[bot]" ])
      @link.absorb!(duplicate)
      assert_equal [ "a[bot]", "b[bot]" ], @link.reload.trusted_bot_logins
    end
  end
end
