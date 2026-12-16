# frozen_string_literal: true

require "sorbet-runtime"
require "rails_mcp_engine"

module CollavreGithub
  module Tools
    class GithubPrDetailsService
      extend T::Sig
      extend ToolMeta
      include Concerns::GithubClientFinder

      tool_name "github_pr_details"
      tool_description <<~DESC.strip
        Get details of a GitHub pull request including title, body, author, files changed, etc.
        Requires the creative to have a connected GitHub repository.
        Deprecated: use pr_details, which works for every pull request provider.
      DESC

      tool_param :creative_id, description: "The ID of the creative with GitHub integration."
      tool_param :repo, description: "Repository full name (e.g., 'owner/repo')."
      tool_param :pr_number, description: "Pull request number."

      sig { params(creative_id: Integer, repo: String, pr_number: Integer).returns(T::Hash[Symbol, T.untyped]) }
      def call(creative_id:, repo:, pr_number:)
        with_github_client(creative_id: creative_id, repo: repo, error_context: "fetch PR details") do |client|
          pr = client.pull_request_details(repo, pr_number)
          return { error: "Pull request not found" } unless pr

          CollavreGithub::PrPayload.details(pr)
        end
      end
    end
  end
end
