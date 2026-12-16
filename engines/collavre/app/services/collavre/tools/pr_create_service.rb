# frozen_string_literal: true

require "sorbet-runtime"
require "rails_mcp_engine"

module Collavre
  module Tools
    class PrCreateService
      extend T::Sig
      extend ToolMeta
      include ChangeRequestTool

      tool_name "pr_create"
      tool_description <<~DESC.strip
        Open a pull request for a repository that has no hosting service behind
        it (for example a plain local git repository) and follow it in a topic.
        Collavre records the pull request; review happens in the topic. Pass the
        output of `git diff <base>...<head>` as diff and the commit messages as
        commits, because the server cannot read your repository. Calling again
        for the same repository and head branch while the pull request is open
        updates it instead of opening another. For a repository connected
        through GitHub, open the pull request with `collavre gh pr create` and
        register it with pr_monitor.
      DESC

      tool_param :topic_id, description: "The Collavre topic id you are working in."
      tool_param :repository, description: "Repository name, e.g. the directory name of the local repository."
      tool_param :base, description: "Branch the change should be merged into."
      tool_param :head, description: "Branch that holds the change."
      tool_param :title, description: "Pull request title."
      tool_param :body, description: "Pull request description (Markdown).", required: false
      tool_param :diff, description: "Unified diff of the change (git diff <base>...<head>).", required: false
      tool_param :commits, description: "Commit messages on the head branch, oldest first.", required: false

      sig do
        params(
          topic_id: Integer, repository: String, base: String, head: String, title: String,
          body: T.nilable(String), diff: T.nilable(String), commits: T.nilable(T::Array[String])
        ).returns(T::Hash[Symbol, T.untyped])
      end
      def call(topic_id:, repository:, base:, head:, title:, body: nil, diff: nil, commits: nil)
        with_topic(topic_id, :feedback) do |topic|
          Collavre::ChangeRequests::Registry.for_repository(topic, repository).create(
            topic: topic, repository: repository, base: base, head: head,
            title: title, body: body, diff: diff, commits: commits
          )
        end
      end
    end
  end
end
