require "test_helper"

class AdminSettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:one)
    @user = users(:two)
  end

  test "should return 404 if not admin" do
    sign_in_as(@user, password: "password")
    get collavre.admin_settings_path
    assert_response :not_found
  end

  test "performance settings are admin-only" do
    sign_in_as(@user, password: "password")
    get collavre.admin_performance_path
    assert_response :not_found
    patch collavre.admin_performance_path, params: { ai_worker_mode: "thread" }
    assert_response :not_found
    assert_nil SystemSetting.find_by(key: "ai_worker_mode")
  end

  test "performance saves both pool sizes and rejects invalid counts atomically" do
    sign_in_as(@admin, password: "password")
    fibers, threads = ENV.values_at("AI_AGENT_FIBERS", "AI_AGENT_THREADS")
    ENV.delete("AI_AGENT_FIBERS")
    ENV.delete("AI_AGENT_THREADS")
    path = collavre.admin_performance_path
    get path
    assert_response :success
    assert_select "a.active[href=?]", path
    assert_select "select#ai_worker_mode option[selected][value=fiber]"
    assert_select "input#ai_worker_fibers[value='40']"
    assert_select "input#ai_worker_threads[value='12']"
    patch path, params: { ai_worker_mode: "thread", ai_worker_threads: "6", ai_worker_fibers: "25" }
    assert_redirected_to path
    assert_equal({ threads: 6 }, SystemSetting.ai_worker_pool)
    patch path, params: { ai_worker_mode: "fiber", ai_worker_threads: "0" }
    assert_response :unprocessable_entity
    assert_equal({ threads: 6 }, SystemSetting.ai_worker_pool)
    patch path, params: { ai_worker_mode: "fiber" }
    assert_redirected_to path
    assert_equal({ fibers: 25 }, SystemSetting.ai_worker_pool)
  ensure
    ENV["AI_AGENT_FIBERS"] = fibers
    ENV["AI_AGENT_THREADS"] = threads
  end

  test "should update settings" do
    sign_in_as(@admin, password: "password")
    patch collavre.admin_settings_path, params: { help_link: "https://new.example.com", auth_providers: [ "email" ] }
    assert_redirected_to collavre.admin_settings_path
    assert_equal "https://new.example.com", SystemSetting.help_menu_link
  end

  test "an administrator can configure screening" do
    sign_in_as(@admin, password: "password")
    patch collavre.admin_ai_path, params: { auth_providers: [ "email" ], screening_enabled: "1", screening_owner_turns: "1",
      screening_threshold: "0.4", screening_block_threshold: "0.8" }

    assert_redirected_to collavre.admin_ai_path
    assert SystemSetting.screening_enabled?
    assert SystemSetting.screening_owner_turns?
    assert_equal 0.4, SystemSetting.screening_threshold
    assert_equal 0.8, SystemSetting.screening_block_threshold

    patch collavre.admin_ai_path, params: { auth_providers: [ "email" ], screening_enabled: "0", screening_owner_turns: "0",
      screening_threshold: "0.5", screening_block_threshold: "0.9" }
    assert_redirected_to collavre.admin_ai_path
    refute SystemSetting.screening_enabled?
    refute SystemSetting.screening_owner_turns?
  end

  test "Typesafe settings are editable as integrations and used by the system screener" do
    sign_in_as(@admin, password: "password")
    key = "administrative-typesafe-secret"
    base = "https://judge.example.test"
    patch collavre.bulk_update_admin_integrations_path, params: { integration_setting: {
      typesafe_api_key: key, typesafe_api_base: base
    } }
    assert_redirected_to collavre.admin_integrations_path

    follow_redirect!
    assert_select "input[name='integration_setting[typesafe_api_key]'].masked-secret-field"
    assert_select "input[name='integration_setting[typesafe_api_base]'][placeholder='#{base}']"
    assert_not_includes response.body, key

    agent = users(:ai_bot)
    task = Collavre::Task.create!(name: "Screen", agent: agent, status: "running")
    client = Object.new
    def client.judge(*) = "judged"
    Collavre::AiClient.stub(:new, ->(**options) {
      assert_equal [ key, base ], options.values_at(:llm_api_key, :gateway_url)
      client
    }) do
      assert_equal "judged", Collavre::Screening::Screener.system(agent: agent, task: task).judge("text")
    end
  end

  test "an administrator can choose the screening error policy" do
    sign_in_as(@admin, password: "password")
    params = { auth_providers: [ "email" ], screening_enabled: "1", screening_threshold: "0.5", screening_block_threshold: "0.9" }
    patch collavre.admin_ai_path, params: params.merge(screening_error_policy: "pass")
    assert_redirected_to collavre.admin_ai_path
    assert_equal "pass", SystemSetting.screening_error_policy

    follow_redirect!
    assert_select "select[name='screening_error_policy'] option[selected][value='pass']"

    patch collavre.admin_ai_path, params: params.merge(screening_error_policy: "allow")
    assert_equal "pass", SystemSetting.screening_error_policy
    patch collavre.admin_ai_path, params: params
    assert_equal "pass", SystemSetting.screening_error_policy
  end

  test "an administrator can choose how agent messages reach the inbox" do
    sign_in_as(@admin, password: "password")
    get collavre.admin_ai_path
    assert_select "select[name='inbox_notice_judge'] option", 3
    assert_select "select[name='inbox_notice_judge'] option[selected][value='trial']",
      text: I18n.t("admin.settings.inbox_notice_judges.trial")

    patch collavre.admin_ai_path, params: { inbox_notice_judge: "enabled" }
    assert_redirected_to collavre.admin_ai_path
    assert_equal "enabled", SystemSetting.inbox_notice_judge

    patch collavre.admin_ai_path, params: { inbox_notice_judge: "sometimes" }
    assert_equal "enabled", SystemSetting.inbox_notice_judge
  end

  test "invalid screening thresholds do not change settings" do
    sign_in_as(@admin, password: "password")
    patch collavre.admin_ai_path, params: { auth_providers: [ "email" ], screening_enabled: "1",
      screening_threshold: "0.8", screening_block_threshold: "0.3" }

    assert_response :unprocessable_entity
    refute SystemSetting.screening_enabled?
    assert_equal 0.5, SystemSetting.screening_threshold
  end

  test "an administrator can configure Jev routing thresholds" do
    sign_in_as(@admin, password: "password")
    get collavre.admin_ai_path
    assert_select "input[name='jev_routing_high_confidence'][value='0.9']"
    assert_select "input[name='jev_routing_action_threshold'][value='0.5']"
    assert_select "input[name='jev_routing_timeout_ms'][value='500']"
    assert_includes response.body, I18n.t("admin.settings.jev_routing_action_threshold_hint")

    patch collavre.admin_ai_path, params: { auth_providers: [ "email" ], jev_routing_high_confidence: "0.8",
      jev_routing_action_threshold: "0.85", jev_routing_timeout_ms: "1500" }

    assert_redirected_to collavre.admin_ai_path
    assert_equal I18n.t("admin.settings.updated"), flash[:notice]
    assert_equal 0.8, SystemSetting.jev_routing_high_confidence
    assert_equal 0.85, SystemSetting.jev_routing_action_threshold
    assert_equal 1500, SystemSetting.jev_routing_timeout_ms
  end

  test "an administrator can turn automatic rerouting off and back on" do
    sign_in_as(@admin, password: "password")
    routing = { auth_providers: [ "email" ], jev_routing_high_confidence: "0.9", jev_routing_action_threshold: "0.5",
                jev_routing_timeout_ms: "500" }
    get collavre.admin_ai_path
    assert_select "input[type='checkbox'][name='routing_auto_reroute'][checked]"

    patch collavre.admin_ai_path, params: routing.merge(routing_auto_reroute: "0")
    assert_redirected_to collavre.admin_ai_path
    refute SystemSetting.routing_auto_reroute?
    get collavre.admin_ai_path
    assert_select "input[type='checkbox'][name='routing_auto_reroute']:not([checked])"

    patch collavre.admin_ai_path, params: { auth_providers: [ "email" ] }
    refute SystemSetting.routing_auto_reroute?

    patch collavre.admin_ai_path, params: routing.merge(routing_auto_reroute: "1")
    assert SystemSetting.routing_auto_reroute?
  end

  test "Jev routing settings are left alone when the form omits them" do
    sign_in_as(@admin, password: "password")
    patch collavre.admin_ai_path, params: { auth_providers: [ "email" ] }

    assert_redirected_to collavre.admin_ai_path
    assert_nil SystemSetting.find_by(key: "jev_routing_high_confidence")
  end

  test "invalid Jev routing confidences do not change settings" do
    sign_in_as(@admin, password: "password")
    help_link = SystemSetting.help_menu_link
    [ [ "0.4", "1.1" ], [ "0", "0.6" ], [ "1.2", "0.5" ], [ "0.9", "0" ], [ "high", "0.5" ] ].each do |high, low|
      patch collavre.admin_ai_path, params: { auth_providers: [ "email" ], help_link: "https://changed.example.com",
        jev_routing_high_confidence: high, jev_routing_action_threshold: low, jev_routing_timeout_ms: "500" }

      assert_response :unprocessable_entity
      assert_includes response.body, I18n.t("admin.settings.jev_routing_invalid_confidences")
    end
    assert_equal help_link, SystemSetting.help_menu_link
    assert_nil SystemSetting.find_by(key: "jev_routing_high_confidence")
  end

  test "invalid Jev routing timeouts do not change settings" do
    sign_in_as(@admin, password: "password")
    [ "99", "10001", "1.5", "" ].each do |timeout|
      patch collavre.admin_ai_path, params: { auth_providers: [ "email" ], jev_routing_high_confidence: "0.9",
        jev_routing_action_threshold: "0.5", jev_routing_timeout_ms: timeout }

      assert_response :unprocessable_entity
      assert_includes response.body, I18n.t("admin.settings.jev_routing_invalid_timeout", min: 100, max: 10_000)
    end
    assert_nil SystemSetting.find_by(key: "jev_routing_timeout_ms")
  end

  test "an administrator can set the global agent prompt slots" do
    sign_in_as(@admin, password: "password")
    get collavre.admin_ai_path
    assert_select "textarea[name='ai_agent_prompt_prefix'][maxlength='8000'][data-prompt-meter-target='input']", text: ""
    assert_select "textarea[name='ai_agent_prompt_suffix']"
    assert_select "p.setting-hint", text: I18n.t("admin.settings.agent_prompt_hint")

    assert_no_difference -> { SystemSetting.count }, -> { Collavre::ActivityLog.count } do
      patch collavre.admin_ai_path, params: { ai_agent_prompt_prefix: " ", ai_agent_prompt_suffix: "" }
    end
    assert_redirected_to collavre.admin_ai_path

    assert_difference -> { Collavre::ActivityLog.where(activity: "ai_agent_prompt_updated").count }, 1 do
      patch collavre.admin_ai_path, params: { ai_agent_prompt_prefix: "  Company\r\nknowledge {{ creative.id }} \r\n", ai_agent_prompt_suffix: "" }
    end
    assert_equal "Company\nknowledge {{ creative.id }}", SystemSetting.ai_agent_prompt_prefix
    assert_equal "", SystemSetting.ai_agent_prompt_suffix
    log = Collavre::ActivityLog.where(activity: "ai_agent_prompt_updated").last
    assert_equal @admin, log.user
    assert_equal({ "key" => "ai_agent_prompt_prefix", "previous" => "", "value" => "Company\nknowledge {{ creative.id }}" }, log.log)

    saved_at = SystemSetting.find_by!(key: "ai_agent_prompt_prefix").updated_at
    travel 1.minute do
      assert_no_difference -> { Collavre::ActivityLog.count } do
        patch collavre.admin_ai_path, params: { ai_agent_prompt_prefix: "Company\r\nknowledge {{ creative.id }}" }
      end
    end
    assert_equal saved_at, SystemSetting.find_by!(key: "ai_agent_prompt_prefix").updated_at

    get collavre.admin_ai_path
    assert_select "textarea[name='ai_agent_prompt_prefix']", text: "Company\nknowledge {{ creative.id }}"
  end

  test "an oversized or malformed global agent prompt is rejected" do
    sign_in_as(@admin, password: "password")

    patch collavre.admin_ai_path, params: { ai_agent_prompt_suffix: "a" * 8001 }
    assert_response :unprocessable_entity
    assert_includes response.body, I18n.t("admin.settings.ai_agent_prompt_too_long", max: 8000)

    patch collavre.admin_ai_path, params: { ai_agent_prompt_suffix: "{% if %}" }
    assert_response :unprocessable_entity
    assert_includes response.body, "Liquid syntax error"
    assert_select "textarea[name='ai_agent_prompt_suffix']", text: "{% if %}"
    assert_nil SystemSetting.find_by(key: "ai_agent_prompt_suffix")

    patch collavre.admin_ai_path, params: { ai_agent_prompt_suffix: "a" * 8000 }
    assert_redirected_to collavre.admin_ai_path
  end

  test "an administrator can configure the routing tier markers" do
    sign_in_as(@admin, password: "password")
    get collavre.admin_ai_path
    assert_select "input[name='llm_tier_light_markers'][value='haiku, mini, flash, nano, lite']"
    assert_select "input[name='llm_tier_deep_markers']" do |inputs|
      assert_includes inputs.first["value"], "fable"
    end
    assert_includes response.body, I18n.t("admin.settings.llm_tier_deep_markers")

    patch collavre.admin_ai_path, params: { auth_providers: [ "email" ], llm_tier_deep_markers: " Sonnet,  GPT-7 sonnet" }

    assert_redirected_to collavre.admin_ai_path
    assert_equal "sonnet, gpt-7", SystemSetting.llm_tier_markers(:deep)
    assert_nil SystemSetting.find_by(key: "llm_tier_light_markers")
    assert_equal :deep, Collavre::Orchestration::LlmTier.for("claude-sonnet-5-5")
    assert_equal :standard, Collavre::Orchestration::LlmTier.for("claude-opus-5-5")

    patch collavre.admin_ai_path, params: { auth_providers: [ "email" ], llm_tier_deep_markers: " " }

    assert_nil SystemSetting.llm_tier_markers(:deep)
    assert_equal :deep, Collavre::Orchestration::LlmTier.for("claude-opus-5-5")
  end

  test "password_min_length is clamped to floor of 8" do
    sign_in_as(@admin, password: "password")

    patch collavre.admin_security_path, params: { password_min_length: 1, auth_providers: [ "email" ] }

    assert_redirected_to collavre.admin_security_path
    Rails.cache.clear
    assert_equal SystemSetting::DEFAULT_PASSWORD_MIN_LENGTH, SystemSetting.password_min_length,
      "password_min_length should be clamped to floor of #{SystemSetting::DEFAULT_PASSWORD_MIN_LENGTH}"
  end

  test "password_min_length is clamped to ceiling of 72" do
    sign_in_as(@admin, password: "password")

    patch collavre.admin_security_path, params: { password_min_length: 100, auth_providers: [ "email" ] }

    assert_redirected_to collavre.admin_security_path
    Rails.cache.clear
    assert_equal 72, SystemSetting.password_min_length,
      "password_min_length should be clamped to ceiling of 72"
  end

  test "password_min_length accepts valid value within range" do
    sign_in_as(@admin, password: "password")

    patch collavre.admin_security_path, params: { password_min_length: 15, auth_providers: [ "email" ] }

    assert_redirected_to collavre.admin_security_path
    Rails.cache.clear
    assert_equal 15, SystemSetting.password_min_length
  end

  test "password_min_length form field has correct min attribute" do
    sign_in_as(@admin, password: "password")

    get collavre.admin_security_path

    assert_response :success
    assert_select "input[name='password_min_length'][min='#{SystemSetting::DEFAULT_PASSWORD_MIN_LENGTH}'][max='72']"
  end

  test "ai_agent_turn_deadline_seconds persists and floors at 60" do
    sign_in_as(@admin, password: "password")

    patch collavre.admin_ai_path, params: { ai_agent_turn_deadline_seconds: 900, auth_providers: [ "email" ] }
    assert_redirected_to collavre.admin_ai_path
    Rails.cache.clear
    assert_equal 900, SystemSetting.ai_agent_turn_deadline_seconds

    patch collavre.admin_ai_path, params: { ai_agent_turn_deadline_seconds: 10, auth_providers: [ "email" ] }
    assert_redirected_to collavre.admin_ai_path
    Rails.cache.clear
    assert_equal SystemSetting::DEFAULT_AI_AGENT_TURN_DEADLINE_SECONDS,
                 SystemSetting.ai_agent_turn_deadline_seconds,
                 "below-floor values fall back to the default"
  end

  test "creative history retention settings persist and enforce minimums" do
    sign_in_as(@admin, password: "password")

    patch collavre.admin_settings_path, params: {
      creative_history_retention_count: 25,
      creative_history_retention_days: 45,
      auth_providers: [ "email" ]
    }
    assert_redirected_to collavre.admin_settings_path
    Rails.cache.clear
    assert_equal 25, SystemSetting.creative_history_retention_count
    assert_equal 45, SystemSetting.creative_history_retention_days

    patch collavre.admin_settings_path, params: {
      creative_history_retention_count: 9,
      creative_history_retention_days: 6,
      auth_providers: [ "email" ]
    }
    assert_redirected_to collavre.admin_settings_path
    Rails.cache.clear
    assert_equal SystemSetting::DEFAULT_CREATIVE_HISTORY_RETENTION_COUNT,
                 SystemSetting.creative_history_retention_count
    assert_equal SystemSetting::DEFAULT_CREATIVE_HISTORY_RETENTION_DAYS,
                 SystemSetting.creative_history_retention_days
  end

  test "creative history retention fields expose their minimums" do
    sign_in_as(@admin, password: "password")

    get collavre.admin_settings_path

    assert_response :success
    assert_select "input[name='creative_history_retention_count'][min='10'][value='50']"
    assert_select "input[name='creative_history_retention_days'][min='7'][value='90']"
  end

  test "update saves both home_page_path and home_page_path_authenticated" do
    sign_in_as(@admin, password: "password")

    patch collavre.admin_settings_path, params: {
      home_page_path: "/creatives",
      home_page_path_authenticated: "/users",
      auth_providers: [ "email" ]
    }

    assert_redirected_to collavre.admin_settings_path
    Rails.cache.clear
    assert_equal "/creatives", SystemSetting.home_page_path
    assert_equal "/users", SystemSetting.home_page_path_authenticated
  end

  test "update clears home_page_path_authenticated when blank, falling back to default" do
    SystemSetting.find_or_create_by!(key: "home_page_path_authenticated") { |s| s.value = "/users" }
    Rails.cache.clear
    assert_equal "/users", SystemSetting.home_page_path_authenticated

    sign_in_as(@admin, password: "password")
    patch collavre.admin_settings_path, params: {
      home_page_path_authenticated: "",
      auth_providers: [ "email" ]
    }

    assert_redirected_to collavre.admin_settings_path
    Rails.cache.clear
    # Stored value is nil, but reader returns the default for authenticated users
    assert_nil SystemSetting.find_by(key: "home_page_path_authenticated")&.value
    assert_equal "/creatives", SystemSetting.home_page_path_authenticated
  end

  test "update rejects invalid home_page_path_authenticated" do
    sign_in_as(@admin, password: "password")

    patch collavre.admin_settings_path, params: {
      home_page_path_authenticated: "https://evil.example.com",
      auth_providers: [ "email" ]
    }

    assert_response :unprocessable_entity
  end

  test "index renders both home path fields" do
    sign_in_as(@admin, password: "password")

    get collavre.admin_settings_path

    assert_response :success
    assert_select "input[name='home_page_path']"
    assert_select "input[name='home_page_path_authenticated']"
  end
  test "the UI tab keeps theme and display hints" do
    sign_in_as(@admin, password: "password")
    get collavre.admin_uiux_path
    assert_select ".setting-hint", count: 5
  end

  test "all sections have localized field hints" do
    SystemSetting::Field::FIELDS.each do |field|
      %i[en ko].each do |locale|
        assert_predicate I18n.t!("admin.settings.#{field.name}_hint", locale: locale, fallback: false), :present?
      end
    end
  end

  test "section comes from the route and unrelated keys are ignored" do
    sign_in_as(@admin, password: "password")
    patch collavre.admin_settings_path, params: { section: "ai", screening_enabled: "1", creatives_login_required: "1" }
    assert_redirected_to collavre.admin_settings_path
    assert SystemSetting.creatives_login_required?
    refute SystemSetting.screening_enabled?
    patch collavre.admin_security_path, params: { auth_providers: [ "" ], creatives_login_required: "0" }
    assert_response :unprocessable_entity
    assert SystemSetting.creatives_login_required?
    assert_select ".flash-alert", text: I18n.t("admin.settings.auth_provider_required")
  end

  test "model and grace period are validated and saved atomically" do
    sign_in_as(@admin, password: "password")
    assert_equal 900, SystemSetting.keep_loop_reconcile_grace_seconds
    patch collavre.admin_ai_path, params: { screening_model: "vendor/model", keep_loop_reconcile_grace_seconds: "60" }
    assert_redirected_to collavre.admin_ai_path

    [ "", "two words", "a" * 256 ].each do |model|
      patch collavre.admin_ai_path, params: { screening_model: model }
      assert_response :unprocessable_entity
      assert_select ".flash-alert", text: I18n.t("admin.settings.invalid_screening_model")
    end
    %w[0 86401 1.5 invalid].each do |grace|
      patch collavre.admin_ai_path, params: { screening_model: "changed", keep_loop_reconcile_grace_seconds: grace }
      assert_response :unprocessable_entity
      assert_select "input[name=screening_model][value=changed]"
    end
    assert_equal "vendor/model", SystemSetting.screening_model
    assert_equal 60, SystemSetting.keep_loop_reconcile_grace_seconds
  end
end
