# frozen_string_literal: true

module CollavreGithub
  # The result shapes of the pull request read tools, shared by the
  # github_pr_* tools and the provider behind the common pr_* tools.
  module PrPayload
    module_function

    def details(pr)
      {
        number: pr.number,
        title: pr.title,
        body: pr.body.to_s.truncate(2000),
        state: pr.state,
        merged: pr.merged,
        author: pr.user&.login,
        created_at: pr.created_at&.iso8601,
        updated_at: pr.updated_at&.iso8601,
        merged_at: pr.merged_at&.iso8601,
        additions: pr.additions,
        deletions: pr.deletions,
        changed_files: pr.changed_files,
        html_url: pr.html_url,
        base_branch: pr.base&.ref,
        head_branch: pr.head&.ref
      }
    end

    def diff(diff, max_length)
      truncated = diff.length > max_length
      diff_text = truncated ? "#{diff[0, max_length]}\n...\n[Diff truncated to #{max_length} characters]" : diff

      { diff: diff_text, truncated: truncated, original_length: diff.length }
    end

    def commits(messages)
      {
        commits: messages.map.with_index(1) { |msg, i| { index: i, message: msg } },
        count: messages.size
      }
    end
  end
end
