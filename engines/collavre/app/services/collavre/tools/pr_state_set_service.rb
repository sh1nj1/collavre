# frozen_string_literal: true

require "sorbet-runtime"
require "rails_mcp_engine"

module Collavre
  module Tools
    class PrStateSetService
      extend T::Sig
      extend ToolMeta
      include ChangeRequestTool

      tool_name "pr_state_set"
      tool_description <<~DESC.strip
        Correct the state of a pull request followed in a topic, for when the
        chip is stuck on the wrong badge (for example a missed GitHub webhook).

        Omit `state` to resynchronize from the provider — that is the
        preferred form, because it cannot record a state the PR does not
        actually have. Pass `state` explicitly to close or reopen a local pull
        request, or as a fallback when no GitHub account is connected for the
        repository.

        Closing (merged / closed_without_merge) posts the closing message and
        stops monitoring; reopening resumes it. Idempotent.
      DESC

      tool_param :topic_id, description: "The Collavre topic id the PR channel is attached to."
      tool_param :pr_url, description: "Pull request URL: a GitHub PR URL, or the pr_url returned by pr_create for a local pull request."
      tool_param :state,
        description: "Target state. Omit to read the real state from the provider.",
        required: false,
        enum: Collavre::ChangeRequestChannel::PR_STATES

      sig { params(topic_id: Integer, pr_url: String, state: T.nilable(String)).returns(T::Hash[Symbol, T.untyped]) }
      def call(topic_id:, pr_url:, state: nil)
        if state.present? && !Collavre::ChangeRequestChannel::PR_STATES.include?(state)
          raise ArgumentError,
            "Invalid state: #{state.inspect} (expected one of #{Collavre::ChangeRequestChannel::PR_STATES.join(', ')})"
        end

        with_pull_request(topic_id, pr_url, :write) do |provider, topic, ref|
          provider.set_state(topic: topic, ref: ref, state: state.presence)
        end
      end
    end
  end
end
