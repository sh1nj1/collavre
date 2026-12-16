# frozen_string_literal: true

require "sorbet-runtime"
require "rails_mcp_engine"

module Collavre
  module Tools
    class PrMonitorService
      extend T::Sig
      extend ToolMeta
      include ChangeRequestTool

      tool_name "pr_monitor"
      tool_description <<~DESC.strip
        Register a pull request in a Collavre topic. Merged and closed PRs are
        recorded with their status and monitoring inactive. For open GitHub
        PRs, comments, reviews, merge conflicts, and failed CI checks are
        posted as topic messages, and verified repository links are checked
        every five minutes for anything missed. If another topic already
        monitors this open GitHub PR under the same repository link, returns
        already_monitored without attaching. A local pull request is followed
        with its state badge. Idempotent.
      DESC

      tool_param :topic_id, description: "The Collavre topic id to attach the PR channel to."
      tool_param :pr_url, description: "Pull request URL: a GitHub PR URL, or the pr_url returned by pr_create for a local pull request."

      sig { params(topic_id: Integer, pr_url: String).returns(T::Hash[Symbol, T.untyped]) }
      def call(topic_id:, pr_url:)
        with_pull_request(topic_id, pr_url, :feedback) { |provider, topic, ref| provider.monitor(topic: topic, ref: ref) }
      end
    end
  end
end
