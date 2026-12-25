# frozen_string_literal: true

module Collavre
  module Search
    # Remembers that every source has been indexed once. Before that, reading the
    # index would hide whatever is missing, so a source that keeps failing holds
    # the previous search in place. An operator can also set the value to "false"
    # to go back to the previous search; sweeps keep it.
    module IndexReadiness
      KEY = "search_index_ready"

      def self.ready?
        SystemSetting.cached_value(KEY) == "true"
      end

      # Called when a sweep ends.
      def self.mark
        return if SystemSetting.exists?(key: KEY)

        missing = %w[creative comment].select { |kind| StaleSources.never_indexed?(kind) }
        return Rails.logger.warn("Search index not ready: #{missing.join(', ')} sources missing") if missing.any?

        SystemSetting.create!(key: KEY, value: "true")
      end
    end
  end
end
