require_relative "../application_system_test_case"

class TemplateViewSystemTest < ApplicationSystemTestCase
  setup do
    SystemSetting.where(key: "creatives_login_required").destroy_all
    @user = User.create!(email: "template-view@example.com", password: SystemHelpers::PASSWORD,
      name: "Guide author", email_verified_at: Time.current, notifications_enabled: false)
    @template = block("Docs", kind: "template")
    @root = block("Private guide", context_ids: [ @template.id ])
    @start = block("Start", @root)
    block("<p>Secret steps</p>", block("Account", @start))
    page.current_window.resize_to(1440, 1000)
    sign_in_via_ui @user
  end

  def block(description, parent = nil, **data)
    Collavre::Creative.create!(user: @user, parent: parent, description: description, data: data)
  end

  test "the Creative menu opens a private guide with its template in a new tab" do
    visit collavre.creatives_path(id: @start.id)
    find("button[aria-controls='creative-overflow-menu']").click
    item = I18n.t("collavre.public_docs.preview.view_as", name: "Docs")
    opened = window_opened_by { click_link item }
    within_window(opened) do
      assert_selector "main h1", text: "Start"
      assert_selector "main p", text: "Secret steps"
      find(".entry summary").click
      assert_selector ".entry details nav a", text: "Account"
      find(".search input").fill_in(with: "secret")
      assert_selector ".results a", text: "Secret steps"
      find(".home").click
      assert_selector ".directory a", text: "Start"
    end
  end
end
