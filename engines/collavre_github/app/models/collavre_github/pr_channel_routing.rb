# frozen_string_literal: true

module CollavreGithub
  # Webhooks and polling share the same membership scope and author checks.
  module PrChannelRouting
    def inject_into_topic!(message, routing_owner_ids: member_owner_ids, **options)
      super(message, routing_owner_ids: routing_owner_ids, **options)
    end

    private

    def member_owner_ids
      RepositoryMembership.routing_owner_ids(topic.creative, repo_full_name)
    end

    def inject_discussion!(message, resource, payload)
      owners = member_owner_ids
      speaker = discussion_speaker(resource, payload, owners)
      inject_into_topic!(speaker ? message.with(speaker: speaker) : message,
        skip_dispatch: speaker.nil?, routing_owner_ids: owners)
    end

    def discussion_speaker(resource, payload, owners)
      uid = resource.dig("user", "id")
      return if uid.blank? || (payload["sender"] && payload.dig("sender", "id") != uid)
      return if resource["updated_at"] && resource["updated_at"] != resource["created_at"]
      return owners && channel_bot_user if resource.dig("user", "type") == "Bot"

      RepositoryMembership.discussion_author(topic.creative, repo_full_name, uid)
    end
  end
end
