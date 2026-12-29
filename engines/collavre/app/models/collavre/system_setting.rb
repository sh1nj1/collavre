module Collavre
  class SystemSetting < ApplicationRecord
    self.table_name = "system_settings"

    AI_WORKER_MODES = %w[fiber thread].freeze
    AI_WORKER_KEYS = %w[ai_worker_mode ai_worker_fibers ai_worker_threads].freeze

    # Read one consistent snapshot when Solid Queue loads its configuration.
    def self.ai_worker_pool
      settings = where(key: AI_WORKER_KEYS).pluck(:key, :value).to_h
      mode = settings.fetch("ai_worker_mode") { default_worker_mode }
      if mode == "thread"
        { threads: settings.fetch("ai_worker_threads") { default_worker_threads }.to_i }
      else
        { fibers: settings.fetch("ai_worker_fibers") { default_worker_fibers }.to_i }
      end
    end

    def self.default_worker_mode
      ENV.fetch("AI_AGENT_FIBERS", "40").to_i.positive? ? "fiber" : "thread"
    end

    def self.default_worker_fibers
      count = ENV["AI_AGENT_FIBERS"].to_i
      count.positive? ? count : 40
    end

    def self.default_worker_threads
      count = ENV["AI_AGENT_THREADS"].to_i
      count.positive? ? count : 12
    end

    def self.ai_worker_mode
      cached_value("ai_worker_mode", default_worker_mode)
    end

    def self.ai_worker_fibers
      cached_value("ai_worker_fibers", default_worker_fibers).to_i
    end

    def self.ai_worker_threads
      cached_value("ai_worker_threads", default_worker_threads).to_i
    end

    # Cache expiry time for settings
    CACHE_EXPIRY = 5.minutes

    # Default values for account lockout
    DEFAULT_MAX_LOGIN_ATTEMPTS = 5
    DEFAULT_LOCKOUT_DURATION_MINUTES = 30

    # Default values for session timeout (in minutes, 0 = no timeout)
    DEFAULT_SESSION_TIMEOUT_MINUTES = 0

    # Default values for password policy
    DEFAULT_PASSWORD_MIN_LENGTH = 8

    # Default values for rate limiting
    DEFAULT_PASSWORD_RESET_RATE_LIMIT = 5
    DEFAULT_PASSWORD_RESET_RATE_PERIOD_MINUTES = 60
    DEFAULT_API_RATE_LIMIT = 100
    DEFAULT_API_RATE_PERIOD_MINUTES = 1

    # Default values for creatives access
    # By default, public access is allowed (false)
    DEFAULT_CREATIVES_LOGIN_REQUIRED = false

    # Default home page path for unauthenticated visitors (nil means use root_path "/")
    DEFAULT_HOME_PAGE_PATH = nil

    # Default home page path for authenticated users.
    # Signed-in visitors hitting "/" are redirected to this path when the
    # admin has not configured a value. Set to "/" via the admin UI to
    # disable the redirect and fall back to the unauthenticated rewrite.
    DEFAULT_HOME_PAGE_PATH_AUTHENTICATED = "/creatives"

    # Default theme IDs (nil means use built-in light/dark)
    # These reference UserTheme IDs for admin-configured custom themes
    DEFAULT_LIGHT_THEME_ID = nil
    DEFAULT_DARK_THEME_ID = nil

    # Default LLM request timeout (seconds)
    DEFAULT_LLM_REQUEST_TIMEOUT_SECONDS = 1800

    # Default wall-clock deadline for one AI agent turn (seconds).
    # A turn is the full LLM -> tools -> LLM loop; llm_request_timeout_seconds
    # bounds only a single request inside it.
    DEFAULT_AI_AGENT_TURN_DEADLINE_SECONDS = 26.hours.to_i

    DEFAULT_KEEP_LOOP_RECONCILE_GRACE_SECONDS = 900

    # Default creative history retention settings
    DEFAULT_CREATIVE_HISTORY_RETENTION_COUNT = 50
    DEFAULT_CREATIVE_HISTORY_RETENTION_DAYS = 90
    MIN_CREATIVE_HISTORY_RETENTION_COUNT = 10
    MIN_CREATIVE_HISTORY_RETENTION_DAYS = 7

    # Default creative display settings (system-wide)
    DEFAULT_DISPLAY_LEVEL = 6
    DEFAULT_COMPLETION_MARK = ""

    # Prompt-injection screening (Collavre::Screening). The probability
    # thresholds apply to the screener's "injection" answer.
    DEFAULT_SCREENING_MODEL = "jev-latest"
    DEFAULT_SCREENING_THRESHOLD = 0.5
    DEFAULT_SCREENING_BLOCK_THRESHOLD = 0.9
    # What happens to a turn a screener could not answer for: ask the agent
    # owner, deliver it unscreened, or refuse it.
    SCREENING_ERROR_POLICIES = %w[approval pass block].freeze
    DEFAULT_SCREENING_ERROR_POLICY = "approval"

    # High confidence applies only to "none". Action probability is independent.
    DEFAULT_JEV_ROUTING_HIGH_CONFIDENCE = 0.9
    DEFAULT_JEV_ROUTING_ACTION_THRESHOLD = 0.5
    DEFAULT_JEV_ROUTING_TIMEOUT_MS = 500
    MAX_JEV_ROUTING_TIMEOUT_MS = 10_000

    # Whether a judge keeps routine agent messages out of the inbox
    # (InboxNotices::Gate): never asked, asked and recorded only, or applied.
    INBOX_NOTICE_JUDGE_MODES = %w[disabled trial enabled].freeze
    DEFAULT_INBOX_NOTICE_JUDGE = "trial"

    # Upper bound for each global agent prompt slot (AiAgent::GlobalPrompt);
    # the text is added to every agent turn.
    MAX_AI_AGENT_PROMPT_LENGTH = 8000

    validates :key, presence: true, uniqueness: true

    # Clear cache after save
    after_commit :clear_cache

    # Cached setting retrieval
    def self.cached_value(key, default = nil)
      Rails.cache.fetch("system_setting:#{key}", expires_in: CACHE_EXPIRY) do
        find_by(key: key)&.value
      end || default
    end

    def self.clear_all_cache
      # Clear known setting keys
      %w[
        ai_worker_mode ai_worker_fibers ai_worker_threads
        read_agent_runtime_states help_menu_link max_login_attempts
        lockout_duration_minutes session_timeout_minutes password_min_length
        password_reset_rate_limit password_reset_rate_period_minutes
        api_rate_limit api_rate_period_minutes auth_providers_disabled
        creatives_login_required home_page_path home_page_path_authenticated default_light_theme_id default_dark_theme_id
        display_level completion_mark keep_loop_reconcile_grace_seconds llm_request_timeout_seconds ai_agent_turn_deadline_seconds
        creative_history_retention_count creative_history_retention_days
        screening_enabled screening_model screening_threshold screening_block_threshold screening_owner_turns
        screening_error_policy jev_routing_high_confidence jev_routing_action_threshold jev_routing_timeout_ms
        llm_tier_light_markers llm_tier_deep_markers routing_auto_reroute inbox_notice_judge
      ].each { |k| Rails.cache.delete("system_setting:#{k}") }
    end

    private

    def clear_cache
      Rails.cache.delete("system_setting:#{key}")
      # If key was changed, well also clear the old key's cache entry
      if saved_change_to_key?
        old_key = saved_change_to_key.first
        Rails.cache.delete("system_setting:#{old_key}") if old_key.present?
      end
    end

    def self.help_menu_link
      cached_value("help_menu_link")
    end

    def self.creatives_login_required?
      cached_value("creatives_login_required", DEFAULT_CREATIVES_LOGIN_REQUIRED.to_s) == "true"
    end

    def self.home_page_path
      value = cached_value("home_page_path")
      value.presence
    end

    def self.home_page_path_authenticated
      value = cached_value("home_page_path_authenticated")
      value.presence || DEFAULT_HOME_PAGE_PATH_AUTHENTICATED
    end

    # Account lockout settings
    def self.max_login_attempts
      cached_value("max_login_attempts")&.to_i || DEFAULT_MAX_LOGIN_ATTEMPTS
    end

    def self.lockout_duration_minutes
      cached_value("lockout_duration_minutes")&.to_i || DEFAULT_LOCKOUT_DURATION_MINUTES
    end

    def self.lockout_duration
      lockout_duration_minutes.minutes
    end

    # Password policy settings (capped at 72 due to bcrypt limit)
    def self.password_min_length
      value = cached_value("password_min_length")&.to_i
      value = DEFAULT_PASSWORD_MIN_LENGTH if value.nil? || value < 1
      [ value, 72 ].min
    end

    # Session timeout settings
    def self.session_timeout_minutes
      cached_value("session_timeout_minutes")&.to_i || DEFAULT_SESSION_TIMEOUT_MINUTES
    end

    def self.session_timeout_enabled?
      session_timeout_minutes > 0
    end

    def self.session_timeout
      session_timeout_minutes.minutes
    end

    # Rate limiting settings - Password Reset
    def self.password_reset_rate_limit
      cached_value("password_reset_rate_limit")&.to_i || DEFAULT_PASSWORD_RESET_RATE_LIMIT
    end

    def self.password_reset_rate_period_minutes
      cached_value("password_reset_rate_period_minutes")&.to_i || DEFAULT_PASSWORD_RESET_RATE_PERIOD_MINUTES
    end

    def self.password_reset_rate_period
      password_reset_rate_period_minutes.minutes
    end

    # Rate limiting settings - API
    def self.api_rate_limit
      cached_value("api_rate_limit")&.to_i || DEFAULT_API_RATE_LIMIT
    end

    def self.api_rate_period_minutes
      cached_value("api_rate_period_minutes")&.to_i || DEFAULT_API_RATE_PERIOD_MINUTES
    end

    def self.api_rate_period
      api_rate_period_minutes.minutes
    end

    # Default theme IDs for users without a personal theme preference
    def self.default_light_theme_id
      value = cached_value("default_light_theme_id")
      value.present? && value.to_i.positive? ? value.to_i : nil
    end

    def self.default_dark_theme_id
      value = cached_value("default_dark_theme_id")
      value.present? && value.to_i.positive? ? value.to_i : nil
    end

    def self.default_light_theme
      id = default_light_theme_id
      id ? Collavre::UserTheme.find_by(id: id) : nil
    end

    def self.default_dark_theme
      id = default_dark_theme_id
      id ? Collavre::UserTheme.find_by(id: id) : nil
    end

    # Creative display settings (system-wide)
    def self.display_level
      cached_value("display_level")&.to_i || DEFAULT_DISPLAY_LEVEL
    end

    def self.completion_mark
      value = cached_value("completion_mark")
      value.nil? ? DEFAULT_COMPLETION_MARK : value
    end

    # LLM request timeout (seconds)
    def self.llm_request_timeout_seconds
      value = cached_value("llm_request_timeout_seconds")&.to_i
      value.nil? || value < 30 ? DEFAULT_LLM_REQUEST_TIMEOUT_SECONDS : value
    end

    # AI agent turn wall-clock deadline (seconds)
    def self.ai_agent_turn_deadline_seconds
      value = cached_value("ai_agent_turn_deadline_seconds")&.to_i
      value.nil? || value < 60 ? DEFAULT_AI_AGENT_TURN_DEADLINE_SECONDS : value
    end

    def self.screening_enabled?
      cached_value("screening_enabled") == "true"
    end

    def self.screening_owner_turns?
      cached_value("screening_owner_turns") == "true"
    end

    def self.keep_loop_reconcile_grace_seconds
      value = cached_value("keep_loop_reconcile_grace_seconds").to_i
      value.positive? ? value : DEFAULT_KEEP_LOOP_RECONCILE_GRACE_SECONDS
    end

    def self.screening_model
      cached_value("screening_model").presence || DEFAULT_SCREENING_MODEL
    end

    def self.screening_threshold
      probability_setting("screening_threshold", DEFAULT_SCREENING_THRESHOLD)
    end

    def self.screening_block_threshold
      [ probability_setting("screening_block_threshold", DEFAULT_SCREENING_BLOCK_THRESHOLD), screening_threshold ].max
    end

    def self.screening_error_policy
      cached_value("screening_error_policy").presence_in(SCREENING_ERROR_POLICIES) || DEFAULT_SCREENING_ERROR_POLICY
    end

    def self.inbox_notice_judge
      cached_value("inbox_notice_judge").presence_in(INBOX_NOTICE_JUDGE_MODES) || DEFAULT_INBOX_NOTICE_JUDGE
    end

    def self.jev_routing_high_confidence
      probability_setting("jev_routing_high_confidence", DEFAULT_JEV_ROUTING_HIGH_CONFIDENCE)
    end

    def self.jev_routing_action_threshold
      probability_setting("jev_routing_action_threshold", DEFAULT_JEV_ROUTING_ACTION_THRESHOLD)
    end

    # Routing runs synchronously in Comment's after_create_commit, so the judge
    # request is capped hard.
    def self.jev_routing_timeout_ms
      value = Integer(cached_value("jev_routing_timeout_ms"), exception: false)
      value&.positive? ? [ value, MAX_JEV_ROUTING_TIMEOUT_MS ].min : DEFAULT_JEV_ROUTING_TIMEOUT_MS
    end

    # On unless an administrator turned it off: a routed turn that cannot run
    # is handed to another agent without anyone asking.
    def self.routing_auto_reroute?
      cached_value("routing_auto_reroute") != "false"
    end

    # Model-name markers of one AI routing tier ("light" / "deep"), as the
    # administrator saved them. nil means unset: Orchestration::LlmTier then
    # uses its built-in defaults.
    def self.llm_tier_markers(tier)
      cached_value("llm_tier_#{tier}_markers").presence
    end

    # Global agent prompt slots, uncached; see AiAgent::GlobalPrompt.
    def self.ai_agent_prompt_prefix
      find_by(key: "ai_agent_prompt_prefix")&.value.to_s
    end

    def self.ai_agent_prompt_suffix
      find_by(key: "ai_agent_prompt_suffix")&.value.to_s
    end

    def self.probability_setting(key, default)
      value = Float(cached_value(key), exception: false)
      value && value > 0 && value <= 1 ? value : default
    end
    private_class_method :probability_setting

    def self.creative_history_retention_count
      value = cached_value("creative_history_retention_count")&.to_i
      value.nil? || value < MIN_CREATIVE_HISTORY_RETENTION_COUNT ? DEFAULT_CREATIVE_HISTORY_RETENTION_COUNT : value
    end

    def self.creative_history_retention_days
      value = cached_value("creative_history_retention_days")&.to_i
      value.nil? || value < MIN_CREATIVE_HISTORY_RETENTION_DAYS ? DEFAULT_CREATIVE_HISTORY_RETENTION_DAYS : value
    end
  end
end
