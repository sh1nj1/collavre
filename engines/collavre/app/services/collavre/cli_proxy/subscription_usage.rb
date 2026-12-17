# frozen_string_literal: true

module Collavre
  module CliProxy
    # Apply the same allowlist on health ingestion and profile reads. A later
    # successful health check does not make a cached quota sample fresh.
    class SubscriptionUsage
      PROVIDERS = %w[claude codex].freeze
      PERIODS = %w[fiveHour weekly].freeze

      def self.normalize(raw)
        return unless raw.is_a?(Hash)

        collected = timestamp(raw["collectedAt"])
        return unless collected && collected.between?(30.minutes.ago, 2.minutes.from_now)

        providers = PROVIDERS.index_with { |name| periods(raw[name]) }.compact_blank
        providers.merge("collectedAt" => collected.iso8601(3)) if providers.any?
      end

      def self.periods(raw)
        return unless raw.is_a?(Hash)

        PERIODS.index_with { |period| window(raw[period]) }.compact
      end

      def self.window(raw)
        return unless raw.is_a?(Hash)

        remaining = raw["remaining"]
        return unless remaining.is_a?(Integer) && remaining.between?(0, 100)

        reset = timestamp(raw["resetsAt"])
        return if raw.key?("resetsAt") && !reset&.future?

        { "remaining" => remaining, "resetsAt" => reset&.iso8601(3) }.compact
      end

      def self.timestamp(value)
        Time.iso8601(value).utc if value.is_a?(String) && value.bytesize <= 40
      rescue ArgumentError
        nil
      end

      private_class_method :periods, :window, :timestamp
    end
  end
end
