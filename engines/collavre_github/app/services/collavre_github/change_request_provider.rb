# frozen_string_literal: true

module CollavreGithub
  # GitHub behind the common pr_* tools. Reads go through an account whose
  # repository link in the topic's creative scope is verified. Opening and
  # merging stay with `collavre gh`, where the credential grant decides whose
  # GitHub account an agent may act as.
  class ChangeRequestProvider < Collavre::ChangeRequests::Provider
    include Tools::Concerns::PrRemoteState

    DIFF_MAX_LENGTH = Tools::GithubPrDiffService::DIFF_MAX_LENGTH
    NO_ACCOUNT = "No verified connected GitHub account for this repository in the topic's creative scope"
    CLI_COMMANDS = { create: "collavre gh pr create", merge: "collavre gh pr merge --squash" }.freeze

    def key
      :github
    end

    def ref_for(url)
      repository, number = parse_pr_url(url)
      Ref.new(repository: repository, number: number, url: url)
    rescue ArgumentError
      nil
    end

    def handles_repository?(topic, repository)
      RepositoryLink.where(creative_id: scoped_creative_ids(topic))
                    .exists?([ "LOWER(repository_full_name) = ?", repository.to_s.downcase ])
    end

    def details(topic:, ref:)
      read(topic, ref) do |client|
        pr = client.pull_request_details(ref.repository, ref.number)
        pr ? PrPayload.details(pr).merge(provider: "github") : { error: "Pull request not found" }
      end
    end

    def diff(topic:, ref:, max_length: nil)
      read(topic, ref) do |client|
        diff = client.pull_request_diff(ref.repository, ref.number)
        diff ? PrPayload.diff(diff, max_length || DIFF_MAX_LENGTH) : { error: "Could not fetch diff", diff: nil }
      end
    end

    def commits(topic:, ref:)
      read(topic, ref) do |client|
        PrPayload.commits(client.pull_request_commit_messages(ref.repository, ref.number))
      end
    end

    def monitor(topic:, ref:)
      Tools::PrMonitorService.new.call(topic_id: topic.id, pr_url: ref.url)
    end

    def set_state(topic:, ref:, state: nil)
      Tools::PrStateSetService.new.call(topic_id: topic.id, pr_url: ref.url, state: state)
    end

    def unsupported_message(operation)
      command = CLI_COMMANDS[operation]
      return super unless command

      "GitHub pull requests are not #{operation == :create ? 'opened' : 'merged'} through this tool. " \
        "Use `#{command}`#{', then register the pull request with pr_monitor' if operation == :create}."
    end

    private

    def read(topic, ref)
      client = verified_github_clients_for(topic, ref.repository).first
      client ? yield(client) : { error: NO_ACCOUNT }
    end
  end
end
