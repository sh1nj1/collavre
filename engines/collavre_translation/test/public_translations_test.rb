require_relative "test_helper"

module CollavreTranslation
  class PublicTranslationsTest < ActionDispatch::IntegrationTest
    include TranslationQueueTestHelper

    setup do
      use_translation_test_queue
      Collavre::SystemSetting.where(key: "creatives_login_required").destroy_all
      CollavreTranslation.model = "test-model"
      @author = users(:one)
      @author.update!(locale: "en", auto_translation_enabled: true)
      @creative = Collavre::Creative.create!(user: @author, description: "A public English document title.")
      @public_share = Collavre::CreativeShare.find_or_create_by!(creative: @creative, user: nil, permission: :read)
      comment_author = users(:two)
      comment_author.update!(auto_translation_enabled: true)
      @comment = @creative.comments.create!(user: comment_author, content: "A public English comment for translation.")
      @creative_url = "/translation/creatives/#{@creative.id}/translation"
      @comment_url = "/translation/comments/#{@comment.id}/translation"
    end

    teardown do
      restore_translation_queue
      CollavreTranslation.model = nil
    end

    test "public descendants inherit the owner's opt-in for anonymous reads and requests" do
      @author.update!(auto_translation_enabled: false)
      child = @creative.children.create!(user: @author, description: "A public child document.")
      url = "/translation/creatives/#{child.id}/translation"
      ChatPreference.create!(user: @author, creative: @creative, enabled: true)

      get url, params: { lang: "ko" }
      assert_response :ok
      post url, params: { lang: "ko" }
      assert_response :ok

      ChatPreference.create!(user: @author, creative: child, enabled: false)
      get url, params: { lang: "ko", auto: "1" }
      assert_response :no_content
      post url, params: { lang: "ko" }
      assert_response :forbidden
    end

    test "owners can enable automatic translation locally with their profile off" do
      @author.update!(auto_translation_enabled: false)
      ChatPreference.create!(user: @author, creative: @creative, enabled: true)
      sign_in_as @author, password: "password"
      get @creative_url, params: { auto: "1", lang: "ko" }
      assert_response :ok
    end

    test "automatic public translation requires both owner and reader preferences" do
      reader = users(:three)
      reader.update!(auto_translation_enabled: true)
      sign_in_as reader, password: "password"
      preference = ChatPreference.create!(user: reader, creative: @creative, enabled: false)
      get @creative_url, params: { auto: "1" }
      assert_response :no_content

      reader.update!(auto_translation_enabled: false)
      preference.update!(enabled: true)
      get @creative_url, params: { auto: "1" }
      assert_response :ok

      ChatPreference.create!(user: @author, creative: @creative, enabled: false)
      get @creative_url, params: { auto: "1" }
      assert_response :no_content
      post @creative_url, params: { auto: "1" }
      assert_response :forbidden
    end

    test "anonymous visitors with read access cannot translate comments" do
      assert_read_only_translation_access
    end

    test "signed-in readers with translation enabled cannot translate comments" do
      reader = users(:three)
      reader.update!(auto_translation_enabled: true)
      sign_in_as reader, password: "password"
      assert_read_only_translation_access
    end

    test "anonymous readers use browser language and lang overrides for both content types" do
      @public_share.update!(permission: :feedback)
      [ [ @creative_url, @creative ], [ @comment_url, @comment ] ].each do |url, source|
        assert_no_difference "Translation.count" do
          get url, headers: { "Accept-Language" => "ko-KR" }
          assert_response :success
        end
        post url, headers: { "Accept-Language" => "ko-KR" }
        assert_response :success
        assert Translation.find_by(translatable: source, target_locale: "ko")
        post url, params: { lang: "en-US" }, headers: { "Accept-Language" => "ko-KR" }
        assert_response :success
        assert Translation.find_by(translatable: source, target_locale: "en")
        post url, params: { lang: "fr" }
        assert_response :unprocessable_entity
      end
    end

    test "global login policy blocks anonymous translation reads and requests before loading resources" do
      Collavre::SystemSetting.create!(key: "creatives_login_required", value: "true")
      [ @creative_url, @comment_url, "/translation/creatives/0/translation", "/translation/comments/0/translation" ].each do |url|
        [ :get, :post ].each do |method|
          assert_no_difference "Translation.count" do
            assert_no_enqueued_jobs only: TranslateJob do
              public_send(method, url, params: { lang: "ko" }, xhr: true)
              assert_response :unauthorized
              assert_empty response.body
            end
          end
        end
      end
      get @creative_url
      assert_redirected_to Collavre::Engine.routes.url_helpers.new_session_path
    end

    test "global login policy permits authenticated readers of public translations" do
      @public_share.update!(permission: :feedback)
      Collavre::SystemSetting.create!(key: "creatives_login_required", value: "true")
      reader = users(:three)
      reader.update!(auto_translation_enabled: true)
      sign_in_as reader, password: "password"
      [ @creative_url, @comment_url ].each do |url|
        [ :get, :post ].each do |method|
          public_send(method, url, params: { lang: "ko" }, xhr: true)
          assert_response :success
        end
      end
    end

    test "public content follows each author setting when the reader enables translation" do
      @public_share.update!(permission: :feedback)
      reader = users(:three)
      reader.update!(locale: "ko", auto_translation_enabled: true)
      sign_in_as reader, password: "password"
      [ @creative_url, @comment_url ].each do |url|
        post url
        assert_response :success
      end
      @author.update!(auto_translation_enabled: false)
      [ :get, :post ].each do |method|
        public_send(method, @creative_url)
        assert_response :forbidden
        public_send(method, @comment_url)
        assert_response :success
      end
      @comment.user.update!(auto_translation_enabled: false)
      assert_no_enqueued_jobs only: TranslateJob do
        get @comment_url
        assert_response :forbidden
        post @comment_url
        assert_response :forbidden
      end
      assert reader.reload.auto_translation_enabled?
    end

    test "signed-in readers who opt out cannot load or request public comment translations" do
      @public_share.update!(permission: :feedback)
      Translation.request!(@comment, "ko").update!(status: "completed", content: "Cached")
      reader = users(:three)
      reader.update!(locale: "ko", auto_translation_enabled: false)
      sign_in_as reader, password: "password"

      assert_no_enqueued_jobs only: TranslateJob do
        get @comment_url
        assert_response :forbidden
        post @comment_url
        assert_response :forbidden
      end
    end

    test "public page mounts translation for anonymous and disabled readers" do
      get "/creatives", params: { id: @creative.id, lang: "ko" }
      assert_response :success
      assert_select '[data-controller="creative-translations"]', count: 1
      users(:three).update!(auto_translation_enabled: false)
      sign_in_as users(:three), password: "password"
      get "/creatives", params: { id: @creative.id }
      assert_response :success
      assert_select '[data-controller="creative-translations"]', count: 1
      assert_select '[data-controller="comment-translation-reader"]', count: 1
    end

    test "disabled readers mount translation for root and search lists" do
      reader = users(:three)
      reader.update!(locale: "ko", auto_translation_enabled: false)
      sign_in_as reader, password: "password"
      [ {}, { search: "public English document" } ].each do |params|
        get "/creatives", params: params
        assert_response :success
        assert_select '[data-controller="creative-translations"]', count: 1
        assert_select '[data-controller="comment-translation-reader"]', count: 1
      end
      get "/creatives.json", params: { search: "public English document", simple: true }
      assert_response :success
      assert_includes response.parsed_body.map { |row| row["id"] }, @creative.id
      get @creative_url, params: { auto: "1" }
      assert_response :no_content
      post @creative_url
      assert_response :success
      assert Translation.for_creative(@creative, "ko")
    end

    test "disabled reader mounts translation for public child under private parent" do
      reader = users(:three)
      reader.update!(auto_translation_enabled: false)
      parent = Collavre::Creative.create!(user: reader, description: "Private parent")
      @creative.update!(parent: parent)
      refute parent.has_permission?(nil, :read)
      assert @creative.has_permission?(nil, :read)
      sign_in_as reader, password: "password"
      get "/creatives", params: { id: parent.id }
      assert_response :success
      assert_select '[data-controller="creative-translations"]', count: 1
      assert_select '[data-controller="comment-translation-reader"]', count: 1
    end

    test "shared comment markup gates lookups without a reader" do
      render = -> { Collavre::CommentsController.render(partial: "collavre/comments/comment", locals: { comment: @comment.reload }) }
      Collavre::Current.set(user: nil) do
        html = render.call
        assert_includes html, "data-comment-translation-template"
        refute_includes html, "data-comment-translation-reader-gated"

        users(:two).update!(auto_translation_enabled: false)
        refute_includes render.call, "data-comment-translation-template"

        @comment.update!(private: true)
        assert_includes render.call, "data-comment-translation-template data-comment-translation-reader-gated"

        @comment.update!(private: false)
        Collavre::CreativeShare.where(creative: @creative, user: nil).destroy_all
        assert_includes render.call, "data-comment-translation-template data-comment-translation-reader-gated"
      end
    end

    test "reader page exposes the reader preference to gated templates" do
      get "/creatives", params: { id: @creative.id }
      follow_redirect! if response.redirect?
      assert_select '[data-comment-translation-reader-enabled-value="false"][data-comment-translation-reader-public-only-value="true"]', count: 1
      reader = users(:three)
      [ true, false ].each do |enabled|
        reader.update!(auto_translation_enabled: enabled)
        sign_in_as reader, password: "password"
        get "/creatives", params: { id: @creative.id }
        follow_redirect! if response.redirect?
        assert_select "[data-comment-translation-reader-enabled-value=\"#{enabled}\"][data-comment-translation-reader-public-only-value=\"false\"]", count: 1
      end
    end

    test "disabled engine does not mount reader controllers" do
      CollavreTranslation.model = ""
      get "/creatives", params: { id: @creative.id }
      follow_redirect! if response.redirect?
      assert_response :success
      assert_select '[data-controller="creative-translations"]', count: 0
      assert_select '[data-controller="comment-translation-reader"]', count: 0
    end

    test "private comments and explicit reader denials remain inaccessible" do
      @comment.update!(private: true)
      reader = users(:three)
      Collavre::CreativeShare.find_or_create_by!(creative: @creative, user: reader, permission: :no_access)
      sign_in_as reader, password: "password"
      [ @creative_url, @comment_url ].each do |url|
        assert_no_enqueued_jobs only: TranslateJob do
          post url
          assert_includes [ 403, 404 ], response.status
        end
      end
    end

    test "agent replies without account opt-in stay reader gated for anonymous visitors" do
      @public_share.update!(permission: :feedback)
      @comment.user.update_columns(llm_vendor: "google", auto_translation_enabled: false)
      html = Collavre::CommentsController.render(partial: "collavre/comments/comment", locals: { comment: @comment.reload })
      assert_includes html, "data-comment-translation-template data-comment-translation-reader-gated"
      post @comment_url
      assert_response :forbidden
    end

    test "agent replies without account opt-in follow signed-in chat preferences" do
      @public_share.update!(permission: :feedback)
      @comment.user.update_columns(llm_vendor: "google", auto_translation_enabled: false)
      reader = users(:three)
      reader.update!(locale: "ko", auto_translation_enabled: false)
      sign_in_as reader, password: "password"
      post @comment_url
      assert_response :forbidden
      preference = ChatPreference.create!(user: reader, creative: @creative, enabled: true)
      post @comment_url
      assert_response :success
      assert Translation.for_comment(@comment, "ko")
      reader.update!(auto_translation_enabled: true)
      preference.update!(enabled: false)
      get @comment_url
      assert_response :forbidden
    end

    test "public system content without an author does not enable translation" do
      comment = Collavre::Comment.new(creative: @creative, user: nil, content: "System notice")
      refute ContentTranslationPolicy.enabled?(comment, @author)
    end

    test "anonymous readers cannot translate private comments" do
      @public_share.update!(permission: :feedback)
      @comment.update!(private: true)
      [ :get, :post ].each do |method|
        public_send(method, @comment_url)
        assert_response :not_found
      end
    end

    test "lang overrides signed in locale without changing the profile" do
      sign_in_as @author, password: "password"
      post @creative_url, params: { lang: "ko" }
      assert_response :success
      assert Translation.for_creative(@creative, "ko")
      assert_equal "en", @author.reload.locale
    end

    private

    def assert_read_only_translation_access
      Translation.request!(@comment, "ko").update!(status: "completed", content: "Cached")
      get @creative_url, params: { lang: "ko" }
      assert_response :ok
      assert_no_enqueued_jobs only: TranslateJob do
        get @comment_url, params: { lang: "ko" }
        assert_response :forbidden
        post @comment_url, params: { lang: "en" }
        assert_response :forbidden
      end
    end
  end
end
