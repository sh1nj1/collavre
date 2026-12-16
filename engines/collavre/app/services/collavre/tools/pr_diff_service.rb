# frozen_string_literal: true

require "sorbet-runtime"
require "rails_mcp_engine"

module Collavre
  module Tools
    class PrDiffService
      extend T::Sig
      extend ToolMeta
      include ChangeRequestTool

      tool_name "pr_diff"
      tool_description "Get the diff of a pull request, for any connected provider. Truncated to max_length characters."

      tool_param :topic_id, description: "The Collavre topic id you are working in."
      tool_param :pr_url, description: "Pull request URL: a GitHub PR URL, or the pr_url returned by pr_create for a local pull request."
      tool_param :max_length, description: "Maximum diff length (default: 10000 chars).", required: false

      sig { params(topic_id: Integer, pr_url: String, max_length: T.nilable(Integer)).returns(T::Hash[Symbol, T.untyped]) }
      def call(topic_id:, pr_url:, max_length: nil)
        with_pull_request(topic_id, pr_url, :read) do |provider, topic, ref|
          provider.diff(topic: topic, ref: ref, max_length: max_length)
        end
      end
    end
  end
end
