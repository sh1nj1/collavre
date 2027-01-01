require_relative "test_helper"

module CollavreTranslation
  class TermsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @url = "/translation/admin/terms"
      @params = entry(ja: " 用語 ", fr: "Terme")
    end

    def entry(**words)
      { term: { labels: words.map { |locale, word| { locale: locale.to_s, word: word } } } }
    end

    test "admins manage both directions from settings" do
      sign_in_as users(:one), password: "password"
      get collavre.admin_settings_path
      assert_select "a[href=?]", @url, text: I18n.t("collavre_translation.terms.title")
      post @url, params: @params
      assert_redirected_to @url
      follow_redirect!
      assert_select "input[value=?]", "用語"
      term = TermLabel.find_by!(locale: "ja", word: "用語").term
      path = "#{@url}/#{term.id}"
      patch path, params: entry(ja: "用語", en: "New term", "zh-Hant": "術語")
      assert_redirected_to @url
      assert_equal "New term", term.reload.labels.find_by!(locale: "en").word
      assert_equal %w[ja en zh-hant], term.labels.map(&:locale)
      post @url, params: entry(ko: "다른", en: "new TERM")
      assert_response :unprocessable_entity
      assert_select "[role=alert]"
      [ entry(ja: " "), entry(ja: " ", en: "ok"), entry(ja: "a", JA: "b"), entry(bad_code: "a", fr: "b") ].each do |invalid|
        patch path, params: invalid
        assert_response :unprocessable_entity
        assert_equal "用語", term.reload.labels.find_by!(locale: "ja").word
      end
      delete path
      assert_redirected_to @url
      assert_not Term.exists?(term.id)
    end

    test "non-admins cannot read or change terms" do
      sign_in_as users(:two), password: "password"
      get @url
      assert_response :not_found
      post @url, params: @params
      assert_response :not_found
      patch "#{@url}/1", params: @params
      assert_response :not_found
      delete "#{@url}/1"
      assert_response :not_found
    end
  end
end
