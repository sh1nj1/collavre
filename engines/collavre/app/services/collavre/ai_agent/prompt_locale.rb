# frozen_string_literal: true

module Collavre
  module AiAgent
    # The language of the system text Collavre writes into an agent's prompt
    # (task id hints, history notices, quote and sub-topic context).
    #
    # It follows the agent, never the ambient I18n.locale: Active Job restores
    # the locale of whoever enqueued the job, so a turn first run from a
    # background dispatch and then resumed by a person's approval would be
    # rendered in two languages. The screened text would differ between the
    # two runs and the approval just given would no longer match it
    # (Screening::TurnGuard compares content digests).
    module PromptLocale
      module_function

      def with(agent, &)
        I18n.with_locale(locale_for(agent), &)
      end

      def locale_for(agent)
        locale = agent&.locale.presence
        locale && I18n.locale_available?(locale) ? locale : I18n.default_locale
      end
    end
  end
end
