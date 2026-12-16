# frozen_string_literal: true

require "sorbet-runtime"
require "rails_mcp_engine"

module Collavre
  module Tools
    class PrDetailsService
      extend T::Sig
      extend ToolMeta
      include ChangeRequestTool

      tool_name "pr_details"
      tool_description "Get a pull request's title, body, author, state and branches, for any connected provider."

      tool_param :topic_id, description: "The Collavre topic id you are working in."
      tool_param :pr_url, description: "Pull request URL: a GitHub PR URL, or the pr_url returned by pr_create for a local pull request."

      sig { params(topic_id: Integer, pr_url: String).returns(T::Hash[Symbol, T.untyped]) }
      def call(topic_id:, pr_url:)
        with_pull_request(topic_id, pr_url, :read) { |provider, topic, ref| provider.details(topic: topic, ref: ref) }
      end
    end
  end
end
