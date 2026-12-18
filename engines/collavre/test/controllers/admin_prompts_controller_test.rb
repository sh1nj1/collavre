require "test_helper"

class AdminPromptsControllerTest < ActionDispatch::IntegrationTest
  test "only system administrators can read or change prompts" do
    sign_in_as(users(:two), password: "password")
    get collavre.admin_prompts_path
    assert_response :not_found
    patch collavre.admin_prompts_path, params: { key: "prompt.agent", value: "changed" }
    assert_response :not_found
    assert_equal Collavre::AiClient::SYSTEM_INSTRUCTIONS, Collavre::InternalPrompt.fetch(:agent)
  end

  test "admins can view every default, override one prompt and clear it" do
    sign_in_as(users(:one), password: "password")
    get collavre.admin_prompts_path
    assert_response :success
    assert_select "textarea[name=value]", count: Collavre::InternalPrompt::TEMPLATES.size
    Collavre::InternalPrompt::TEMPLATES.each_value do |template|
      assert_predicate template.default, :present?
      %i[en ko].each { |locale| assert I18n.exists?("admin.prompts.#{template.name}", locale) }
    end

    patch collavre.admin_prompts_path, params: { key: "prompt.agent", value: "Custom\r\n<script>test</script>" }
    assert_response :redirect
    follow_redirect!
    assert_select "textarea[id='value-prompt.agent']", text: /Custom/
    assert_select "script", text: "test", count: 0
    assert_equal "Custom\n<script>test</script>", Collavre::AiSystemPromptRenderer.render(template: nil)
    assert_equal "Specific", Collavre::AiSystemPromptRenderer.render(template: "Specific")

    patch collavre.admin_prompts_path, params: { key: "prompt.agent", value: " " }
    assert_response :redirect
    assert_equal Collavre::AiClient::SYSTEM_INSTRUCTIONS, Collavre::AiSystemPromptRenderer.render(template: nil)
  end

  test "localized overrides validate variables and substitute user content only once" do
    sign_in_as(users(:one), password: "password")
    key = "prompt.a2a_completion_instruction.ko"
    patch collavre.admin_prompts_path, params: { key: key, value: "Report to %{sender_name}" }
    assert_response :redirect
    I18n.with_locale(:ko) do
      assert_equal "Report to %{other}", Collavre::InternalPrompt.fetch(:a2a_completion_instruction, sender_name: "%{other}")
    end
    I18n.with_locale(:en) do
      assert_equal I18n.t("collavre.ai_agent.a2a.completion_instruction", sender_name: "A"),
        Collavre::InternalPrompt.fetch(:a2a_completion_instruction, sender_name: "A")
    end
    patch collavre.admin_prompts_path, params: { key: key, value: "Report to %{unknown}" }
    assert_response :unprocessable_entity
    assert_select "details[open] .flash-alert"
    assert_equal "Report to %{sender_name}", SystemSetting.find_by!(key: key).value

    patch collavre.admin_prompts_path, params: { key: "screening_enabled", value: "false" }
    assert_response :bad_request
    patch collavre.admin_prompts_path, params: { key: key, value: [ "invalid" ] }
    assert_response :bad_request
  end
end
