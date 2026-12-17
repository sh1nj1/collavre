# frozen_string_literal: true

module Collavre
  class AiClient
    # Recording inbound activity locks and touches the task, so it can fail on
    # the database while the provider stream itself is healthy. That is an
    # application failure, not a provider error: AiClient#chat must not turn it
    # into "AI Error" text and return normally, or the interrupted turn is
    # marked done with the rest of its response lost. Wrapped so
    # ErrorHandling#report_chat_error can tell it from a provider error — even
    # under a transport error's cause chain — and restore the original for the
    # job's failure handling.
    class ActivityRecordingError < StandardError
      attr_reader :original

      def self.record!
        Current.agent_lifecycle&.record_activity!
      rescue CancelledError
        raise
      rescue StandardError => e
        raise new(e)
      end

      def initialize(original)
        @original = original
        super(original.message)
        set_backtrace(original.backtrace)
      end
    end
  end
end
