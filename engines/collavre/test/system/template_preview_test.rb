require_relative "../application_system_test_case"

class TemplatePreviewSystemTest < ApplicationSystemTestCase
  setup do
    SystemSetting.where(key: "creatives_login_required").destroy_all
    @user = User.create!(email: "template-preview@example.com", password: SystemHelpers::PASSWORD,
      name: "Template author", email_verified_at: Time.current, notifications_enabled: false)
    @folder = block("Templates")
    @template = block("Docs", @folder, kind: "template")
    root = block("Guide", context_ids: [ @template.id ])
    start = block("Start", root)
    block("<p>Real body <a href='https://example.com/x'>elsewhere</a></p>", block("Account", start))
    block("Finish", root)
    perform_enqueued_jobs { Collavre::CreativeShare.create!(creative: root, user: nil, permission: :read) }
    page.current_window.resize_to(1440, 1000)
    sign_in_via_ui @user
  end

  def block(description, parent = nil, **data)
    Collavre::Creative.create!(user: @user, parent: parent, description: description, data: data)
  end

  test "a template is a thumbnail in the tree and a live viewer once opened" do
    visit collavre.creatives_path(id: @folder.id)
    within_frame(find("creative-tree-row[creative-id='#{@template.id}'] .template-preview iframe")) do
      assert_selector "main h1", text: "Start"
    end
    find("creative-tree-row[creative-id='#{@template.id}'] .template-preview").click

    assert_selector ".creative-tree-title > .template-preview a", text: I18n.t("collavre.public_docs.preview.open")
    frame = find(".creative-tree-title > .template-preview iframe")
    ratio = page.evaluate_script("arguments[0].getBoundingClientRect().width / arguments[0].parentElement.clientWidth", frame)
    assert_in_delta 1, ratio, 0.02
    within_frame(frame) { assert_selector "main a[target=_blank]", text: "elsewhere" }
    click_inside(frame, ".entry summary")
    within_frame(frame) { assert_selector ".entry details nav a", text: "Account" }
    click_inside(frame, ".home")
    within_frame(frame) { assert_selector ".directory a", text: "Finish" }
  end

  # ChromeDriver ignores the frame's scale when it clicks an element inside, so
  # press the point where a person sees it.
  def click_inside(frame, selector)
    x, y = page.evaluate_script(<<~JS, frame, selector)
      ((frame, selector) => {
        const outer = frame.getBoundingClientRect()
        const inner = frame.contentDocument.querySelector(selector).getBoundingClientRect()
        const scale = outer.width / frame.offsetWidth
        return [outer.x + (inner.x + inner.width / 2) * scale, outer.y + (inner.y + inner.height / 2) * scale]
      })(arguments[0], arguments[1])
    JS
    page.driver.browser.action.move_to_location(x.round, y.round).click.perform
  end
end
