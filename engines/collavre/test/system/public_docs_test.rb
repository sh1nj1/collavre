require_relative "../application_system_test_case"

class PublicDocsSystemTest < ApplicationSystemTestCase
  setup do
    SystemSetting.where(key: "creatives_login_required").destroy_all
    template = block("Docs", kind: "template")
    root = block("Guide", context_ids: [ template.id ])
    @page = block("Start", root)
    @first, @second, @third = %w[Account Billing Support].map do |name|
      block(name, @page).tap { |section| 12.times { |n| block("<p>#{name} line #{n}</p>", section) } }
    end
    block("Finish", root)
    perform_enqueued_jobs { Collavre::CreativeShare.create!(creative: root, user: nil, permission: :read) }
    page.current_window.resize_to(1440, 900)
    visit collavre.public_creative_path(public_id: @page.ensure_public_id!, slug: @page.public_slug)
  end

  def block(description, parent = nil, **data)
    Collavre::Creative.create!(user: users(:one), parent: parent, description: description, data: data)
  end

  def assert_current_section(section)
    assert_selector ".toc a[aria-current=location]", count: 1
    assert_selector ".toc a[aria-current=location][href='#c-#{section.id}']"
  end

  test "the outline follows the reader and ends on the last section" do
    assert_current_section @first
    page.execute_script("document.getElementById('c-#{@second.id}').scrollIntoView()")
    assert_current_section @second
    page.execute_script("scrollTo(0, document.documentElement.scrollHeight)")
    assert_current_section @third
  end

  test "copy page copies the article with and without the clipboard API" do
    page.execute_script(<<~JS)
      Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: async (text) => { window.copied = text } } })
    JS
    find(".toc button", text: I18n.t("collavre.public_docs.copy")).click
    assert_selector ".toc button", text: I18n.t("collavre.public_docs.copied")
    text = page.evaluate_script("window.copied")
    assert text.start_with?("Start\n\nAccount\n\nAccount line 0"), text
    assert_no_match(/Finish/, text)
    assert_selector ".toc button", text: I18n.t("collavre.public_docs.copy")

    page.execute_script(<<~JS)
      Object.defineProperty(navigator, 'clipboard', { configurable: true, value: undefined })
      document.execCommand = () => { window.fallback = document.activeElement.value; return true }
    JS
    find(".toc button").click
    assert_selector ".toc button", text: I18n.t("collavre.public_docs.copied")
    assert_equal text, page.evaluate_script("window.fallback").gsub("\r\n", "\n")
    assert_no_selector "body > textarea", visible: :all
  end

  test "a refused copy never claims success" do
    page.execute_script(<<~JS)
      Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: async () => { window.refused = true; throw new Error() } } })
    JS
    find(".toc button").click
    assert page.evaluate_script("window.refused")
    assert_selector ".toc button", text: I18n.t("collavre.public_docs.copy")
  end

  test "header search opens the collapsed mobile menu and filters it without overflow" do
    page.current_window.resize_to(500, 900)
    visit page.current_path
    assert_no_selector ".entry"
    find(".mast input[type=search]").set("fin")
    assert_selector ".entry", count: 1, text: "Finish"
    assert_selector ".page-tools button"
    assert_no_selector ".toc"
    assert page.evaluate_script("document.documentElement.scrollWidth <= document.documentElement.clientWidth")
  end
end
