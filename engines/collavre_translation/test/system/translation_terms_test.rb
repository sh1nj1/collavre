require_relative "../../../collavre/test/application_system_test_case"

class TranslationTermsTest < ApplicationSystemTestCase
  test "admin manages glossary entries from settings" do
    admin = users(:one)
    admin.update!(password: SystemHelpers::PASSWORD, email_verified_at: Time.current, locale: "en")
    sign_in_via_ui(admin)
    visit collavre.admin_settings_path
    click_link "Translation glossary"
    within("#new_term") do
      click_button "Add language"
      [ [ "ja", "用語" ], [ "fr", "Terme" ], [ "en", "Term" ] ].each_with_index do |(language, word), i|
        within(all(".term-label")[i]) do
          fill_in "Language code", with: language
          fill_in "Term", with: word
        end
      end
      click_button "Add"
    end
    assert_field "Term", with: "Term"
    term = CollavreTranslation::TermLabel.find_by!(locale: "ja", word: "用語").term
    within("#term_#{term.id}") do
      assert_equal find_button("Save").rect.height, find_button("Delete").rect.height
      first(".term-label").click_button "Remove language"
      within(all(".term-label").last) { fill_in "Term", with: "Updated" }
      click_button "Save"
    end
    assert_field "Term", with: "Updated"
    within("#term_#{term.id}") { click_button "Delete" }
    find("dialog[role=alertdialog] .modal-dialog-btn-danger").click
    assert_no_selector "#term_#{term.id}"
    assert_not CollavreTranslation::Term.exists?(term.id)
  end
end
