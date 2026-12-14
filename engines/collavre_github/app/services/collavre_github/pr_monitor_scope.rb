# frozen_string_literal: true

module CollavreGithub
  # Topics inheriting the same repository link share a monitor. Independent
  # links must never suppress one another or expose another tenant's topic.
  class PrMonitorScope
    def self.for_channel(channel)
      new(channel.topic, channel.repo_full_name, channel.pr_number)
    end

    def initialize(topic, repo, number)
      @topic = topic
      @repo = repo.downcase
      @number = number
    end

    def creative_id
      @creative_id ||= linked_ancestor(@topic.creative)
    end

    # Serialize first attachment even when there is no channel row to lock.
    def attach
      Collavre::Creative.find(creative_id).with_lock do
        yield unless monitored_elsewhere?
      end
    end

    # An opened redelivery must leave a dismissed or detached chip alone.
    def auto_attach
      attach do
        next if matching_channels.exists?(topic_id: @topic.id)

        GithubPrChannel.create!(
          topic: @topic, config: { "repo_full_name" => @repo, "pr_number" => @number, "pr_state" => "open" }
        )
      end
    end

    def deliver_once(channel, delivered_scopes, event:, payload:, delivery:)
      channel.with_lock do
        next unless channel.active? && !channel.dismissed?

        if delivered_scopes.include?(creative_id)
          close_duplicate(channel, event, payload)
        else
          channel.deliver_event!(event: event, payload: payload, delivery: delivery)
          delivered_scopes.add(creative_id)
        end
      end
    end

    def monitored_elsewhere?
      first = matching_channels.active.not_dismissed.order(:id)
        .detect { |channel| channel.pr_state == "open" && linked_ancestor(channel.topic.creative) == creative_id }
      first.present? && first.topic_id != @topic.id
    end

    private

    def matching_channels
      GithubPrChannel.where(pr_number: @number).where("LOWER(repo_full_name) = ?", @repo)
    end

    # Keep legacy duplicate badges accurate without a second workflow.
    def close_duplicate(channel, event, payload)
      return unless event == "pull_request" && payload["action"] == "closed"

      channel.pr_state = payload.dig("pull_request", "merged") ? "merged" : "closed_without_merge"
      channel.detach!
    end

    def linked_ancestor(creative)
      ids = [ creative.id ] + creative.ancestors.pluck(:id)
      linked = RepositoryLink.where(creative_id: ids)
        .where("LOWER(repository_full_name) = ?", @repo).pluck(:creative_id)
      ids.find { |id| linked.include?(id) } || creative.id
    end
  end
end
