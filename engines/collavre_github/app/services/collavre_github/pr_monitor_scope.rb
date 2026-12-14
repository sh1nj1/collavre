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

    def self.dispatch(channels, event:, payload:, delivery:)
      channels.group_by { |channel| for_channel(channel).creative_id }.each do |id, group|
        if event == "pull_request" && payload["action"] == "closed"
          close_group(id, group, payload, delivery)
        else
          group.any? { |channel| deliver(channel, event, payload, delivery) }
        end
      end
    end

    def self.deliver(channel, event, payload, delivery)
      channel.with_lock do
        next unless channel.active? && !channel.dismissed?

        channel.deliver_event!(event: event, payload: payload, delivery: delivery)
        true
      end
    rescue => e
      Rails.logger.error("[CollavreGithub] channel #{channel.id} dispatch failed: #{e.class}: #{e.message}")
      false
    end

    # Share the attachment lock and commit all detaches together. A competing
    # delivery may have collected the same candidates before this lock.
    def self.close_group(id, group, payload, delivery)
      Collavre::Creative.find(id).with_lock do
        owner, *duplicates = GithubPrChannel.where(id: group.map(&:id)).active.not_dismissed.order(:id).lock.to_a
        next unless owner

        owner.deliver_event!(event: "pull_request", payload: payload, delivery: delivery)
        duplicates.each do |channel|
          channel.pr_state = owner.pr_state
          channel.detach!
        end
      end
    end
    private_class_method :deliver, :close_group

    def monitored_elsewhere?
      first = matching_channels.active.not_dismissed.order(:id)
        .detect { |channel| channel.pr_state == "open" && linked_ancestor(channel.topic.creative) == creative_id }
      first.present? && first.topic_id != @topic.id
    end

    private

    def matching_channels
      GithubPrChannel.where(pr_number: @number).where("LOWER(repo_full_name) = ?", @repo)
    end

    def linked_ancestor(creative)
      ids = [ creative.id ] + creative.ancestors.pluck(:id)
      linked = RepositoryLink.where(creative_id: ids)
        .where("LOWER(repository_full_name) = ?", @repo).pluck(:creative_id)
      ids.find { |id| linked.include?(id) } || creative.id
    end
  end
end
