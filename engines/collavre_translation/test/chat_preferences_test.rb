require_relative "test_helper"

module CollavreTranslation
  class ChatPreferencesTest < ActionDispatch::IntegrationTest
    setup do
      @user = users(:one)
      @user.update!(locale: "ko", auto_translation_enabled: false)
      sign_in_as @user, password: "password"
      @root = Collavre::Creative.create!(user: @user, description: "Root")
      @parent = @root.children.create!(user: @user, description: "Parent")
      @child = @parent.children.create!(user: @user, description: "Child")
    end

    test "nearest override wins, resetting restores inheritance and profile fallback" do
      comment = @child.comments.create!(user: @user, content: "A message for the reader")
      url = "/translation/comments/#{comment.id}/translation"
      set_mode(@root, "on")
      get url
      assert_response :success
      assert ContentTranslationPolicy.enabled?(@child, @user)
      set_mode(@parent, "off")
      get url
      assert_response :forbidden
      set_mode(@child, "on")
      assert_equal false, response.parsed_body["inherited"]
      get url
      assert_response :success
      set_mode(@child, "off")
      set_mode(@child, "inherit")
      assert_equal false, response.parsed_body["enabled"]
      set_mode(@parent, "inherit")
      get preference_url(@child)
      assert_equal true, response.parsed_body["enabled"]
      set_mode(@root, "inherit")
      assert_equal false, response.parsed_body["enabled"]
      @user.update!(auto_translation_enabled: true)
      get preference_url(@child)
      assert_equal true, response.parsed_body["enabled"]
    end

    test "creative cache and requests respect the nearest setting, with manual translation still available" do
      url = "/translation/creatives/#{@child.id}/translation"
      set_mode(@root, "on")
      get url, params: { auto: "1" }
      assert_equal "missing", response.parsed_body["status"]
      post url
      assert_response :success
      @user.update!(auto_translation_enabled: true)
      set_mode(@parent, "off")
      get url, params: { auto: "1" }
      assert_response :no_content
      post url, params: { auto: "1" }
      assert_response :forbidden
      get url, params: { manual: "1" }
      assert_response :success
      set_mode(@parent, "inherit")
      get url
      assert_response :success
    end

    test "menu shows only the reader's setting and inherited state" do
      ChatPreference.create!(user: users(:two), creative: @child, enabled: false)
      set_mode(@root, "on")
      get "/creatives?id=#{@child.id}"
      assert_response :success
      assert_select '#creative-overflow-menu select[data-controller="chat-preference"]' do
        assert_select 'option[value="inherit"][selected]', text: /켜기|On/
        assert_select "option", count: 3
      end
      assert_select '[data-creative-translations-scoped-value="true"]'
      assert_select '[data-auto-translation-setting]', text: /자동 번역|Auto-translate/
      assert_select '[data-comment-translation-reader-scoped-value="true"]'
    end

    test "rejects invalid modes and unreadable creatives" do
      other = Collavre::Creative.create!(user: users(:two), description: "Private")
      assert_no_difference "ChatPreference.count" do
        patch preference_url(@child), params: { mode: "invalid" }, as: :json
        assert_response :unprocessable_entity
        patch preference_url(other), params: { mode: "on" }, as: :json
        assert_response :forbidden
      end
    end

    private

    def preference_url(creative)
      "/translation/creatives/#{creative.id}/chat_preference"
    end

    def set_mode(creative, mode)
      patch preference_url(creative), params: { mode: mode }, as: :json
      assert_response :success
      assert_equal mode, response.parsed_body["mode"]
    end
  end
end
