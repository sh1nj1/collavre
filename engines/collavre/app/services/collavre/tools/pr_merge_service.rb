# frozen_string_literal: true

require "sorbet-runtime"
require "rails_mcp_engine"

module Collavre
  module Tools
    class PrMergeService
      extend T::Sig
      extend ToolMeta
      include ChangeRequestTool

      tool_name "pr_merge"
      tool_description <<~DESC.strip
        Mark a local pull request as merged after you squash-merged its head
        branch into the base branch in the repository. Posts the closing message
        to every topic following the pull request and stops monitoring. Requires
        write permission. Merging a GitHub pull request is not supported here;
        use `collavre gh pr merge --squash`.
      DESC

      tool_param :topic_id, description: "The Collavre topic id you are working in."
      tool_param :pr_url, description: "Pull request URL: a GitHub PR URL, or the pr_url returned by pr_create for a local pull request."
      tool_param :merge_commit_sha, description: "SHA of the squash commit on the base branch.", required: false

      sig { params(topic_id: Integer, pr_url: String, merge_commit_sha: T.nilable(String)).returns(T::Hash[Symbol, T.untyped]) }
      def call(topic_id:, pr_url:, merge_commit_sha: nil)
        with_pull_request(topic_id, pr_url, :write) do |provider, topic, ref|
          provider.merge(topic: topic, ref: ref, merge_commit_sha: merge_commit_sha)
        end
      end
    end
  end
end
