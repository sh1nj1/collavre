require_relative "../../../collavre/test/application_system_test_case"

class TranslationTermsTest < ApplicationSystemTestCase
  test "admin manages glossary entries from settings" do
    admin = users(:one)
    admin.update!(password: SystemHelpers::PASSWORD, email_verified_at: Time.current, locale: "en")
    sign_in_via_ui(admin)
    visit collavre.admin_settings_path
    click_link "Translation glossary"
    within("#new_term") do
      fill_in "Korean", with: "용어"
      fill_in "English", with: "Term"
      click_button "Add"
    end
    assert_field "English", with: "Term"
    term = CollavreTranslation::Term.find_by!(ko: "용어")
    within("#term_#{term.id}") do
      assert_equal find_button("Save").rect.height, find_button("Delete").rect.height
      fill_in "English", with: "Updated"
      click_button "Save"
    end
    assert_field "English", with: "Updated"
    within("#term_#{term.id}") { click_button "Delete" }
    find("dialog[role=alertdialog] .modal-dialog-btn-danger").click
    assert_no_selector "#term_#{term.id}"
    assert_not CollavreTranslation::Term.exists?(term.id)
  end
end
