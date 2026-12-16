# frozen_string_literal: true

module Collavre
  class InboxAttention < ApplicationRecord
    # The moments an attention can be put off to, in the current time zone.
    module SnoozePreset
      MORNING_HOUR = 9
      EVENING_HOUR = 18

      # Presets still ahead of +now+, as { key => time }.
      def self.options(now = Time.current)
        {
          "hour" => now + 1.hour,
          "evening" => now.change(hour: EVENING_HOUR),
          "tomorrow" => now.tomorrow.change(hour: MORNING_HOUR),
          "next_week" => now.next_occurring(:monday).change(hour: MORNING_HOUR)
        }.select { |_key, time| time > now }
      end

      def self.time_for(key, now = Time.current)
        options(now)[key.to_s]
      end
    end
  end
end
