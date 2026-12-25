module Collavre
  class AiClient
    module RubyLlmChat
      private

      def chat_with_ruby_llm(contents, tools:, &block)
        response_content = +""
        error_message = nil
        input_tokens = nil
        output_tokens = nil

        response = complete_conversation(contents, tools, response_content, &block)
        if response
          if response.content.present?
            response_content = response.content.to_s
            @handed_off = true
          end

          input_tokens = response.tokens&.input
          output_tokens = response.tokens&.output
        end

        response_content.presence
      rescue ApprovalPendingError, CancelledError
        raise
      rescue StandardError => e
        # Nothing came back at all means nothing was handed over — see
        # #last_handoff_failed?. Asked of @handed_off rather than of the buffer,
        # and not `blank?`: a delta of exactly "\n\n" is content the branch above
        # deliberately keeps, so `blank?` calls a stream that broke after a
        # paragraph break a failed handoff, and the buffer either way says nothing
        # about the content-less chunks. The two are the same
        # boundary asked two ways, and Task#ended_undelivered? reads a row carrying
        # both as undelivered — so it has to be impossible to record both.
        @last_handoff_failed = !@handed_off
        error_message = report_chat_error(e, response_content)
        @failure_kind = ProviderFailure.classify(error_message)
        yield "\n\n#{ProviderFailure::BANNER} #{error_message}" if block_given?
        nil
      ensure
        finalize_chat_usage(response, contents, response_content, error_message, input_tokens, output_tokens)
      end

      def complete_conversation(contents, tools, response_content)
        normalized_vendor = vendor.to_s.downcase
        unless VENDOR_TO_PROVIDER.key?(normalized_vendor)
          Rails.logger.warn "Unsupported LLM vendor '#{@vendor}'. Attempting to use default (google)."
        end

        prepare_gate_conversation(contents, tools)

        @conversation.complete do |chunk|
          # A chunk at all is the provider having accepted the request and begun
          # answering — the earliest acceptance observable from here, and the
          # analogue of the gateway run id the OpenClaw adapter records.
          #
          # Set above the empty check, not below it: role-only and tool-call
          # chunks carry no content, and a conversation that reached its tools has
          # not merely been handed the payload, it has acted on it — this
          # product's tools write creatives and post comments. A turn classified
          # as a failed handoff has everything it swallowed dispatched again, and
          # the restored turn runs those tools a second time.
          # Marked before observe_chunk: a listener there may raise CancelledError,
          # and the chunk that reached it is already proof of handoff.
          @handed_off = true
          observe_chunk(chunk)
          delta = extract_chunk_content(chunk).to_s
          # Deliberately NOT `blank?`. A delta of exactly "\n\n" — the paragraph
          # break, which providers routinely emit as a token of its own — is
          # blank? == true, so skipping blanks deletes it. And the deleted delta is
          # never yielded, so it is gone from the caller's stream too: AiAgentService
          # persists ResponseStreamer#content, which is built only from the yielded
          # deltas, and the reply lands in the database with its paragraphs glued
          # together. Only truly empty deltas (role-only / tool-call chunks carry no
          # content) are skippable.
          next if delta.empty?

          response_content << delta
          yield delta if block_given?
        end
      end
    end
  end
end
