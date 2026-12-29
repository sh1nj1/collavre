require_relative "../application_system_test_case"

class AdminSettingsTabsTest < ApplicationSystemTestCase
  test "each section saves independently and remains selected" do
    admin = users(:one)
    admin.update!(password: SystemHelpers::PASSWORD, email_verified_at: Time.current)
    sign_in_via_ui(admin)
    visit collavre.admin_settings_path
    assert_selector ".tab-list .tab-button", count: 9 + Collavre::ViewExtensions.for_slot(:admin_tabs).size
    find(".tab-list a[href='#{collavre.admin_performance_path}']").click
    select "Thread", from: "ai_worker_mode"
    size = Collavre::ApplicationRecord.connection_pool.size
    fill_in "ai_worker_threads", with: size.to_s
    warning = I18n.t("admin.settings.ai_worker_pool_warning", size: size).sub("__REQUIRED__", (size + 2).to_s)
    assert_selector "[role=alert]", text: warning
    select "Fiber", from: "ai_worker_mode"
    assert_no_text warning
    fill_in "ai_worker_threads", with: (size - 2).to_s
    select "Thread", from: "ai_worker_mode"
    save_section(collavre.admin_performance_path)
    assert_equal({ threads: size - 2 }, SystemSetting.ai_worker_pool)

    find(".tab-list a[href='#{collavre.admin_prompts_path}']").click
    within("details[id='prompt.agent']") do
      find("summary").click
      find("textarea").set("Respond briefly")
      find("input[type='submit']").click
    end
    assert_selector "details[id='prompt.agent'] summary", text: "Customized"
    assert_equal "Respond briefly", Collavre::InternalPrompt.fetch(:agent)

    visit collavre.admin_settings_path
    check "creatives_login_required"
    save_section(collavre.admin_settings_path)

    find(".tab-list a[href='#{collavre.admin_ai_path}']").click
    check "screening_enabled"
    fill_in "screening_model", with: "jev-test", fill_options: { clear: :backspace }
    save_section(collavre.admin_ai_path)

    find(".tab-list a[href='#{collavre.admin_security_path}']").click
    fill_in "password_min_length", with: "14", fill_options: { clear: :backspace }
    save_section(collavre.admin_security_path)
    assert_equal 14, SystemSetting.password_min_length
    assert SystemSetting.creatives_login_required?
    assert SystemSetting.screening_enabled?
    assert_equal "jev-test", SystemSetting.screening_model
  end

  test "the global agent prompt shows its length and token estimate while typing" do
    admin = users(:one)
    admin.update!(password: SystemHelpers::PASSWORD, email_verified_at: Time.current)
    sign_in_via_ui(admin)
    visit collavre.admin_ai_path
    meter = "[data-controller='prompt-meter']:has(textarea[name='ai_agent_prompt_suffix']) [data-prompt-meter-target='output']"
    assert_selector meter, text: I18n.t("admin.settings.ai_agent_prompt_meter", max: 8000).sub("__COUNT__", "0").sub("__TOKENS__", "0")

    fill_in "ai_agent_prompt_suffix", with: "Reply in one line"
    assert_selector meter, text: I18n.t("admin.settings.ai_agent_prompt_meter", max: 8000).sub("__COUNT__", "17").sub("__TOKENS__", "5")
    save_section(collavre.admin_ai_path)

    assert_equal "Reply in one line", SystemSetting.ai_agent_prompt_suffix
    assert_field "ai_agent_prompt_suffix", with: "Reply in one line"
  end

  private

  def save_section(path)
    page.execute_script("document.body.dataset.beforeSave = 1")
    find('.tab-panel input[type="submit"]').click
    assert_no_selector "body[data-before-save]"
    assert_selector ".tab-list .active[href='#{path}']"
    assert_no_selector ".flash-alert"
    assert_no_selector "html[aria-busy=true]"
  end
end
