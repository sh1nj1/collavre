# frozen_string_literal: true

module Collavre
  # Topic chip for a pull request, whichever service hosts it. Holds what every
  # provider shares: the open / merged / closed badge and the lifecycle
  # messages. A subclass supplies `pr_url`, and `i18n_scope` when its wording
  # differs.
  class ChangeRequestChannel < Channel
    self.table_name = "channels"

    # PR lifecycle state used by the chip badge color. Defaults to "open" so
    # freshly attached channels render the green badge before any close event
    # has been received. Persisted in `config` to avoid a schema change for a
    # channel-subtype-specific concern.
    PR_STATES = %w[open merged closed_without_merge].freeze

    def repo_full_name
      config["repo_full_name"]
    end

    def pr_number
      config["pr_number"].to_i
    end

    def pr_url
      raise NotImplementedError, "#{self.class} must implement #pr_url"
    end

    def label
      pr_t("label", number: pr_number)
    end

    # Chip fallbacks: derived directly from config so the chip can render the
    # full "PR #N" + URL immediately on attach, without waiting for the first
    # event to populate latest_label / latest_link.
    def default_label
      label
    end

    def default_link
      pr_url
    end

    def badge_state
      pr_state
    end

    def badge_title
      pr_t("badge.#{pr_state}", default: pr_state)
    end

    def pr_state
      state = config["pr_state"].to_s
      PR_STATES.include?(state) ? state : "open"
    end

    # Symmetric with the reader: refuse to persist values outside PR_STATES
    # rather than silently downgrading to "open" at read time. Without this
    # any caller that mistypes (e.g. "merged_") would corrupt the badge color
    # with no error surfaced.
    def pr_state=(value)
      value = value.to_s
      raise ArgumentError, "Invalid pr_state: #{value.inspect}" unless PR_STATES.include?(value)
      self.config = config.merge("pr_state" => value)
    end

    def attached_message
      pr_message(attached_message_text)
    end

    def attached_message_text
      pr_t("attached_message", label: label, url: pr_url)
    end

    # Closing message for `state` (merged / closed_without_merge). Public so
    # ChannelStateUpdater posts the exact same text an incoming provider event
    # would have, instead of maintaining a second copy.
    def closed_message(state = pr_state)
      verb = state.to_s == "merged" ? pr_t("state_merged") : pr_t("state_closed")
      pr_message(pr_t("closed_message", label: label, verb: verb))
    end

    def reopened_message
      pr_message(pr_t("reopened_message", label: label, url: pr_url))
    end

    # A provider with no external event source has nothing to handle.
    def handle(event:, payload:)
      nil
    end

    private

    def i18n_scope
      "collavre.channel.pr"
    end

    # Looked up under the provider's own scope, so each key is resolved at
    # run time rather than written out in full here.
    def pr_t(key, **opts)
      I18n.t("#{i18n_scope}.#{key}", **opts)
    end

    def pr_message(text)
      Collavre::Channel::InjectedMessage.new(speaker: channel_bot_user, message: text, label: label, link: pr_url)
    end

    def channel_bot_user
      @channel_bot_user ||= Collavre::Channel.bot_user
    end
  end
end
