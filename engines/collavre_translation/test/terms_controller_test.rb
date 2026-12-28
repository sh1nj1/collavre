require_relative "test_helper"

module CollavreTranslation
  class TermsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @url = "/translation/admin/terms"
      @params = { term: { ko: " 용어 ", en: "Term" } }
    end

    test "admins manage both directions from settings" do
      sign_in_as users(:one), password: "password"
      get collavre.admin_settings_path
      assert_select "a[href=?]", @url, text: I18n.t("collavre_translation.terms.title")
      post @url, params: @params
      assert_redirected_to @url
      follow_redirect!
      assert_select "input[value=?]", "용어"
      term = Term.find_by!(ko: "용어")
      path = "#{@url}/#{term.id}"
      patch path, params: { term: { en: "New term" } }
      assert_redirected_to @url
      assert_equal "New term", term.reload.en
      post @url, params: { term: { ko: "다른", en: "new TERM" } }
      assert_response :unprocessable_entity
      assert_select "[role=alert]"
      patch path, params: { term: { ko: " " } }
      assert_response :unprocessable_entity
      assert_equal "용어", term.reload.ko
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
