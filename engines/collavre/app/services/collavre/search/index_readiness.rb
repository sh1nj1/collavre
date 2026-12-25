# frozen_string_literal: true

module Collavre
  module Search
    # Remembers that the first sweep covered every source. Before that, reading
    # the index would hide whatever it has not reached yet. An operator can set
    # the value to "false" to go back to the previous search; sweeps keep it.
    module IndexReadiness
      KEY = "search_index_ready"

      def self.ready?
        SystemSetting.cached_value(KEY) == "true"
      end

      def self.mark
        SystemSetting.find_or_create_by!(key: KEY) { |setting| setting.value = "true" }
      end
    end
  end
end
