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
    # The label returns after 2 seconds, exactly as long as the default wait.
    assert_selector ".toc button", text: I18n.t("collavre.public_docs.copy"), wait: 5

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

  test "search lists matching blocks and opens one by keyboard" do
    search = find(".mast input[type=search]")
    search.set("billing line 11")
    assert_selector ".results a", count: 1, text: "Billing line 11"
    search.send_keys(:down)
    assert_equal "Billing line 11", page.evaluate_script("document.activeElement.querySelector('small').textContent")
    page.driver.browser.switch_to.active_element.send_keys(:enter)
    assert_no_selector ".results"
    assert_match(/#c-\d+\z/, page.current_url)
    search.set("no such words")
    assert_selector ".results [role=status]", text: I18n.t("collavre.public_docs.no_results")
    search.send_keys(:escape)
    assert_no_selector ".results"
    search.set("finish")
    assert_selector ".results a", text: "Finish"
    search.send_keys(:enter)
    assert_selector "main h1", text: "Finish"
  end

  test "a failed search says so" do
    page.execute_script("window.fetch = async () => ({ ok: false })")
    find(".mast input[type=search]").set("finish")
    assert_selector ".results [role=status]", text: I18n.t("collavre.public_docs.search_failed")
  end

  test "the theme switch overrides the system and survives navigation" do
    background = -> { page.evaluate_script("getComputedStyle(document.body).backgroundColor") }
    before = background.call
    find(".theme").click
    switched = background.call
    assert_not_equal before, switched
    click_link "Finish", match: :first
    assert_selector "main h1", text: "Finish"
    assert_equal switched, background.call
    find(".theme").click
    assert_equal before, background.call
  end

  test "the language switch keeps the page and section" do
    visit "#{page.current_path}?locale=en#c-#{@second.id}"
    click_link "한국어"
    assert_selector "html[lang=ko]"
    assert page.current_url.end_with?("?locale=ko#c-#{@second.id}"), page.current_url
    click_link "Finish", match: :first
    assert_selector "main h1", text: "Finish"
    assert_selector "html[lang=ko]"
  end

  test "the header lines up with the columns at every desktop width" do
    [ 1000, 1440, 2560 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      edges = page.evaluate_script(<<~JS)
        (() => {
          const box = (selector) => document.querySelector(selector).getBoundingClientRect()
          const inset = (selector) => parseFloat(getComputedStyle(document.querySelector(selector)).paddingLeft)
          return {
            brand: box(".mast > a").left, menu: box(".menu summary").left + inset(".menu summary"),
            tools: box(".tools").right, columns: box(".layout").right, bar: box(".mast").width, page: document.documentElement.clientWidth
          }
        })()
      JS
      assert_in_delta edges["menu"], edges["brand"], 1, "left edge at #{width}px"
      assert_in_delta edges["columns"] - 24, edges["tools"], 1, "right edge at #{width}px"
      assert_equal edges["page"], edges["bar"], "the bar still spans the page at #{width}px"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "header tools and results fit a phone" do
    page.current_window.resize_to(500, 900)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 375, height: 800, deviceScaleFactor: 1, mobile: true)
    visit page.current_path
    assert_selector ".page-tools button"
    assert_no_selector ".toc"
    find(".mast input[type=search]").set("finish")
    assert_selector ".results a", text: "Finish"
    assert page.evaluate_script("document.documentElement.scrollWidth <= 375")
    box = page.evaluate_script("(({ left, right }) => [left, right])(document.querySelector('.results').getBoundingClientRect())")
    assert box.first >= 0 && box.last <= 375, box.inspect
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end
