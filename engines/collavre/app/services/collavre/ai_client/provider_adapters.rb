module Collavre
  class AiClient
    # Registered adapters receive session metadata and a lifecycle checkpoint.
    # They expose handoff state even when streaming exits through an exception.
    module ProviderAdapters
      extend ActiveSupport::Concern

      class_methods do
        def adapter_registry
          @adapter_registry ||= {}
        end

        def register_adapter(vendor, adapter_class)
          adapter_registry[vendor.to_s.strip.downcase] = adapter_class
        end
      end

      private

      def chat_with_adapter(adapter_class, messages_data, &block)
        adapter = build_provider_adapter(adapter_class, messages_data)
        response_content, error_message = prepare_adapter_usage

        begin
          response_content = adapter.chat(messages_data, &block)
        rescue StandardError => e
          error_message = e.message
          raise
        ensure
          # The adapter can know that the gateway accepted the request before
          # the caller's streaming block raises (notably CancelledError). Copy
          # both answers while unwinding as well as on a normal return, so
          # AiAgentService can persist the actual handoff rather than infer it
          # from how #chat exited.
          @last_handoff_failed = adapter.last_handoff_failed?
          @handed_off = adapter.handed_off?
          finish_usage_tracking

          if @log_interactions
            log_interaction(
              messages: messages_data[:messages],
              tools: [],
              response_content: response_content,
              error_message: error_message,
              input_tokens: nil,
              output_tokens: nil
            )
          end
        end

        response_content
      end

      def build_provider_adapter(adapter_class, messages_data)
        # Prefer resolved system_prompt from SessionContextResolver over instance default.
        # key?(:system_prompt) distinguishes "not provided" (Array input) from "explicitly nil" (incremental session).
        resolved_system_prompt = messages_data.key?(:system_prompt) ? messages_data[:system_prompt] : system_prompt
        user = context&.dig(:user)
        # before_tool_call is the client's lifecycle checkpoint (terminal
        # status + turn deadline). The base client fires it at RubyLLM
        # tool-call boundaries; this path never reaches those, so the adapter
        # gets the same callable to poll mid-stream instead.
        adapter_class.new(
          user: user,
          system_prompt: resolved_system_prompt,
          context: context,
          lifecycle_check: @before_tool_call,
          request_timeout_seconds: @request_timeout_seconds
        )
      end

      def prepare_adapter_usage
        start_usage_tracking(measurement: "run")
        [ nil, nil ]
      end

      def normalize_messages_input(input)
        return input if input.is_a?(Hash)

        {
          messages: Array(input).map { |m| m.merge(kind: :trigger) },
          first_message: true,
          context_changed: false
        }
      end
    end
  end
end
