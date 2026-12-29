# frozen_string_literal: true

require_relative "../application_system_test_case"
require_relative "../support/workflow_creative_helper"

class CreativeTypeEditorTest < ApplicationSystemTestCase
  include WorkflowCreativeHelper

  setup do
    @user = users(:one)
    @user.update!(locale: "en", email_verified_at: Time.current)
    @creative = create_workflow_creative(description: "Type selector test")
    resize_window_to
    sign_in_via_ui(@user, password: "password")
  end

  test "search selects workflow rule and the server enforces rule placement" do
    open_editor
    find(".lexical-content-editable").set("Edited body and type")
    find(".creative-type-trigger").click
    fill_in "inline-creative-type", with: "Work"
    find("#inline-creative-type").send_keys(:enter)
    assert_selector ".creative-type-trigger", text: "⚡ #{I18n.t("collavre.creatives.types.workflow_rule")}"
    find("#inline-close").click
    assert_selector "[role=alert]", text: I18n.t("collavre.creatives.types.errors.incompatible")
    assert_selector ".lexical-content-editable", text: "Edited body and type"
    assert_equal "", @creative.reload.creative_type
    assert_no_link I18n.t("collavre.creatives.types.workflow_rule")
  end

  test "selecting Template reveals Docs without searching for a layout" do
    open_editor
    assert_no_selector "[data-template-presets]"
    find(".creative-type-trigger").click
    find("[role=option]", text: "Template").click
    assert_selector "[data-template-presets]", text: "Docs"
    assert_selector "[data-template-presets] input[type=radio]", count: 1
    assert_type_saved "template"
    choose "Docs"
    assert_type_saved "template"
    source = Collavre::PublicDocs::TemplateSource
    body = find("#markdown-editor-textarea").value
    assert_includes body, "Type selector test"
    assert_includes body, source.built_in("docs")
    assert_equal source.built_in("docs").strip, source.read(@creative.reload) { true }.strip
    assert_equal "docs", @creative.reload.data["template_preset"]
    find("#inline-close").click
    open_editor(source: true)
    assert_checked_field "Docs"
    assert_equal body, find("#markdown-editor-textarea").value
    fill_in "markdown-editor-textarea", with: body.sub("mast", "custom-header")
    assert page.evaluate_async_script("window.creativeRowEditor.flush().then(arguments[0])")
    assert_includes source.read(@creative.reload) { true }, "custom-header"
    assert_equal source.built_in("docs"), source.read(@creative) { false }
  end

  test "a direct body save keeps a preset changed elsewhere while the editor is open" do
    @creative.update!(data: { "kind" => "template", "template_preset" => "docs" })
    open_editor
    assert_checked_field "Docs"
    @creative.update!(data: @creative.data.except("template_preset"))
    find(".lexical-content-editable").set("Edited handbook")
    assert page.evaluate_async_script("window.creativeRowEditor.flush().then(arguments[0])")
    assert_includes @creative.reload.description, "Edited handbook"
    assert_nil @creative.data["template_preset"]
  end

  test "custom addition saves immediately and reloads" do
    open_editor
    find(".creative-type-trigger").click
    fill_in "inline-creative-type", with: "Project Plan"
    find("#inline-creative-type").send_keys(:escape)
    assert_selector ".creative-type-trigger", text: "General"
    assert_equal "", @creative.reload.creative_type
    find(".creative-type-trigger").click
    fill_in "inline-creative-type", with: "Project Plan"
    find("[role=option]", text: 'Add type "project plan"').click
    assert_selector ".creative-type-trigger", text: "project plan"
    assert_type_saved "project plan"
    # The acknowledged type is the new baseline, so cancel has nothing to revert.
    assert_no_button "Cancel type change"
    assert_selector ".creative-type-trigger", text: "project plan"
    find(".creative-type-trigger").click
    fill_in "inline-creative-type", with: "General"
    find("#inline-creative-type").send_keys(:enter)
    assert_selector ".creative-type-trigger", text: "General"
    assert_type_saved ""
    find(".creative-type-trigger").click
    fill_in "inline-creative-type", with: "Project Plan"
    find("#inline-creative-type").send_keys(:enter)
    assert_type_saved "project plan"
    find("#inline-close").click
    assert_no_selector "#inline-edit-form", visible: true
    page.document.synchronize(5, errors: [ Minitest::Assertion ]) do
      assert_equal "project plan", @creative.reload.creative_type
    end
    open_editor
    assert_selector ".creative-type-trigger", text: "project plan"
    find(".creative-type-trigger").click
    fill_in "inline-creative-type", with: "project"
    assert_selector "[role=option]", text: "project plan"
    assert_no_selector "[role=option]", text: 'Add type "project plan"'
    page.save_screenshot(Rails.root.join("tmp/creative-type-desktop.png"))
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 1, mobile: true)
    assert_selector ".creative-type-trigger[aria-expanded=true]"
    page.document.synchronize(5, errors: [ Minitest::Assertion ]) do
      assert page.evaluate_script(<<~JS)
        (() => {
          const editor = document.querySelector('.creative-type-editor');
          const popup = document.querySelector('#inline-type-popup').getBoundingClientRect();
          return window.innerWidth === 390 && editor.scrollWidth <= editor.clientWidth &&
            editor.getBoundingClientRect().right <= window.innerWidth &&
            popup.left >= 0 && popup.right <= window.innerWidth;
        })()
      JS
    end
    page.save_screenshot(Rails.root.join("tmp/creative-type-mobile.png"))
    find("#inline-creative-type").send_keys(:escape)
    assert_selector ".creative-type-trigger:focus"
    find(".creative-type-trigger").click
    assert_field "inline-creative-type", with: ""
    find(".creative-type-trigger").click
    assert_no_selector "#inline-type-popup"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "rejected reverse conversion retains body and type until repaired" do
    @creative.update!(data: { "kind" => "project", "workflow_rule" => { "on" => "comment_created" } })
    open_editor
    find(".lexical-content-editable").set("Keep this draft")
    find(".creative-type-trigger").click
    fill_in "inline-creative-type", with: "General"
    find("#inline-creative-type").send_keys(:enter)
    find("#inline-close").click
    assert_selector "[role=alert]", text: I18n.t("collavre.creatives.types.errors.data_present")
    assert_selector ".lexical-content-editable", text: "Keep this draft"
    assert_selector ".creative-type-trigger", text: "General"
    assert_equal "project", @creative.reload.creative_type
    click_button "Cancel type change"
    find("#inline-close").click
    assert_no_selector "#inline-edit-form", visible: true
    page.document.synchronize(5, errors: [ Minitest::Assertion ]) do
      assert_includes @creative.reload.effective_description, "Keep this draft"
    end
  end

  test "canceling an unsent type on a new blank row does not create a creative" do
    open_editor
    find("#inline-add").click
    assert_selector '#inline-edit-form-element[data-creative-id=""]'
    assert_selector "[data-editor-ready=true] .lexical-content-editable:focus"
    assert_no_difference "Creative.count" do
      # Select and cancel in one browser task, before the autosave debounce fires.
      page.execute_script <<~JS
        const input = document.getElementById('inline-creative-type');
        document.querySelector('.creative-type-trigger').click();
        input.value = 'Workflow';
        input.dispatchEvent(new Event('input', { bubbles: true }));
        input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
        document.querySelector('[data-type-cancel]').click();
      JS
      assert_selector ".creative-type-trigger", text: "General"
      find("#inline-close").click
      assert_no_selector "#inline-edit-form", visible: true
    end
  end

  test "Korean labels and reserved inbox control" do
    @user.update!(locale: "ko")
    @creative.update!(data: { "kind" => "inbox" })
    open_editor
    assert_selector ".creative-type-trigger:disabled", text: "인박스"
    assert_no_button "타입 변경 취소"
  end

  private

  # Type selections save immediately; wait for the client acknowledgment so a
  # following cancel compares against the saved baseline, not an in-flight one.
  def assert_type_saved(value)
    assert_selector "#inline-save-status[data-state=saved]"
    page.document.synchronize(5, errors: [ Minitest::Assertion ]) do
      assert_equal value, @creative.reload.creative_type
    end
  end

  def open_editor(source: false)
    visit collavre.creatives_path
    row = find("#creative-#{@creative.id}")
    row.find(".creative-content").hover
    row.find(".edit-inline-btn").click
    return assert_selector("#markdown-editor-textarea") if source

    assert_selector "[data-editor-ready=true] .lexical-content-editable:focus"
  end
end
