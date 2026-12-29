# frozen_string_literal: true

module Collavre
  class SystemSetting
    class Field < Data.define(:section, :group, :key, :type, :default, :range)
      def self.for(section)
        FIELDS.select { |field| field.section == section }
      end

      def name
        { help_menu_link: :help_link, auth_providers_disabled: :auth_providers }.fetch(key, key)
      end

      def current
        case type
        when :boolean then SystemSetting.public_send("#{key}?")
        when :markers then Orchestration::LlmTier.marker_lists.fetch(key.to_s.split("_")[2].to_sym)
        when :providers then provider_keys - SystemSetting.cached_value(key.to_s).to_s.split(",")
        else SystemSetting.public_send(key)
        end
      end

      def provider_keys
        Rails.application.config.auth_providers.pluck(:key).map(&:to_s)
      end

      def integer(input)
        value = Integer(input.to_s, 10, exception: false)
        return value if range.cover?(value)
        return (value || 0).clamp(range) if type == :clamped
        return default if type == :integer

        invalid!(:invalid_worker_count, max: range.end) if section == :performance
        error = key == :jev_routing_timeout_ms ? :jev_routing_invalid_timeout : :invalid_grace
        invalid!(error, min: range.begin, max: range.end)
      end

      def probability(input)
        value = Float(input, exception: false)
        return value if range.cover?(value) && value.positive?

        invalid!(group == :screening ? :screening_invalid_thresholds : :jev_routing_invalid_confidences)
      end

      def model(input)
        value = input.is_a?(String) ? input.strip : ""
        invalid!(:invalid_screening_model) unless range.cover?(value.length) && value.match?(/\A[[:graph:]]+\z/)

        value
      end

      def prompt(input)
        value = input.to_s.gsub(/\r\n?/, "\n").strip
        invalid!(:ai_agent_prompt_too_long, max: range.end) unless range.cover?(value.length)
        Liquid::Template.parse(value, error_mode: :strict)
        value
      rescue Liquid::SyntaxError => e
        invalid!(:ai_agent_prompt_invalid_liquid, error: e.message)
      end

      def providers(input)
        enabled = provider_keys & Array(input)
        invalid!(:auth_provider_required) if enabled.empty?
        (provider_keys - enabled).join(",")
      end

      def invalid!(error, **options)
        setting = SystemSetting.new(key: key)
        setting.errors.add(:base, I18n.t("admin.settings.#{error}", **options))
        raise ActiveRecord::RecordInvalid, setting
      end

      FIELDS = [
        new(:performance, :ai_worker, :ai_worker_mode, :policy, nil, AI_WORKER_MODES),
        new(:performance, :ai_worker, :ai_worker_fibers, :strict, 40, 1..1000),
        new(:performance, :ai_worker, :ai_worker_threads, :strict, 12, 1..1000),
        new(:general, :general, :help_menu_link, :text, nil, nil),
        new(:general, :general, :creatives_login_required, :boolean, DEFAULT_CREATIVES_LOGIN_REQUIRED, nil),
        new(:general, :general, :home_page_path, :path, DEFAULT_HOME_PAGE_PATH, nil),
        new(:general, :general, :home_page_path_authenticated, :path, DEFAULT_HOME_PAGE_PATH_AUTHENTICATED, nil),
        new(:general, :creative_history, :creative_history_retention_count, :integer, DEFAULT_CREATIVE_HISTORY_RETENTION_COUNT, MIN_CREATIVE_HISTORY_RETENTION_COUNT..),
        new(:general, :creative_history, :creative_history_retention_days, :integer, DEFAULT_CREATIVE_HISTORY_RETENTION_DAYS, MIN_CREATIVE_HISTORY_RETENTION_DAYS..),
        new(:security, :auth_providers, :auth_providers_disabled, :providers, [], nil),
        new(:security, :account_lockout, :max_login_attempts, :integer, DEFAULT_MAX_LOGIN_ATTEMPTS, 1..100),
        new(:security, :account_lockout, :lockout_duration_minutes, :integer, DEFAULT_LOCKOUT_DURATION_MINUTES, 1..1440),
        new(:security, :password_policy, :password_min_length, :clamped, DEFAULT_PASSWORD_MIN_LENGTH, DEFAULT_PASSWORD_MIN_LENGTH..72),
        new(:security, :session_timeout, :session_timeout_minutes, :clamped, DEFAULT_SESSION_TIMEOUT_MINUTES, 0..10080),
        new(:security, :password_reset_rate, :password_reset_rate_limit, :integer, DEFAULT_PASSWORD_RESET_RATE_LIMIT, 1..1000),
        new(:security, :password_reset_rate, :password_reset_rate_period_minutes, :integer, DEFAULT_PASSWORD_RESET_RATE_PERIOD_MINUTES, 1..1440),
        new(:security, :api_rate, :api_rate_limit, :integer, DEFAULT_API_RATE_LIMIT, 1..10000),
        new(:security, :api_rate, :api_rate_period_minutes, :integer, DEFAULT_API_RATE_PERIOD_MINUTES, 1..60),
        new(:ai, :screening, :screening_enabled, :boolean, false, nil),
        new(:ai, :screening, :screening_owner_turns, :boolean, false, nil),
        new(:ai, :screening, :screening_model, :model, DEFAULT_SCREENING_MODEL, 1..255),
        new(:ai, :screening, :screening_threshold, :probability, DEFAULT_SCREENING_THRESHOLD, 0..1),
        new(:ai, :screening, :screening_block_threshold, :probability, DEFAULT_SCREENING_BLOCK_THRESHOLD, 0..1),
        new(:ai, :screening, :screening_error_policy, :policy, DEFAULT_SCREENING_ERROR_POLICY, SCREENING_ERROR_POLICIES),
        new(:ai, :jev_routing, :jev_routing_high_confidence, :probability, DEFAULT_JEV_ROUTING_HIGH_CONFIDENCE, 0..1),
        new(:ai, :jev_routing, :jev_routing_action_threshold, :probability, DEFAULT_JEV_ROUTING_ACTION_THRESHOLD, 0..1),
        new(:ai, :jev_routing, :jev_routing_timeout_ms, :strict, DEFAULT_JEV_ROUTING_TIMEOUT_MS, 100..MAX_JEV_ROUTING_TIMEOUT_MS),
        new(:ai, :jev_routing, :routing_auto_reroute, :boolean, true, nil),
        new(:ai, :inbox_notices, :inbox_notice_judge, :policy, DEFAULT_INBOX_NOTICE_JUDGE, INBOX_NOTICE_JUDGE_MODES),
        new(:ai, :tiers, :llm_tier_light_markers, :markers, nil, nil),
        new(:ai, :tiers, :llm_tier_deep_markers, :markers, nil, nil),
        new(:ai, :agent_prompt, :ai_agent_prompt_prefix, :prompt, "", 0..MAX_AI_AGENT_PROMPT_LENGTH),
        new(:ai, :agent_prompt, :ai_agent_prompt_suffix, :prompt, "", 0..MAX_AI_AGENT_PROMPT_LENGTH),
        new(:ai, :llm_settings, :llm_request_timeout_seconds, :integer, DEFAULT_LLM_REQUEST_TIMEOUT_SECONDS, 30..),
        new(:ai, :llm_settings, :ai_agent_turn_deadline_seconds, :integer, DEFAULT_AI_AGENT_TURN_DEADLINE_SECONDS, 60..),
        new(:ai, :llm_settings, :keep_loop_reconcile_grace_seconds, :strict, DEFAULT_KEEP_LOOP_RECONCILE_GRACE_SECONDS, 1..86400)
      ].freeze
    end
  end
end
