# frozen_string_literal: true

module Collavre
  # Called once per registration or onboarding, under the inbox lock.
  module InboxAgentTopic
    module_function

    def create_for_registration!(owner, agent)
      return if agent.claude_channel_agent? || !agent.supports?(:chat)

      inbox = owner.inbox_creative
      inbox.with_lock { create!(inbox, agent) }
    end

    def create!(inbox, agent)
      share = ensure_share(inbox, agent)
      return unless CreativeShare.permissions[share.permission] >= CreativeShare.permissions[:feedback]

      topic = inbox.topics.create!(name: available_name(inbox, agent.name), user: inbox.user, primary_agent: agent)
      # No user_id: the client auto-selects topics its own user created, which
      # would pull them out of the conversation that registered the agent.
      ActiveRecord.after_all_transactions_commit do
        TopicsChannel.broadcast_to(inbox, action: "created", topic: Topics::Serializer.call(topic))
      end
      topic
    end

    def ensure_share(inbox, agent)
      CreativeShare.find_or_create_by!(creative: inbox, user: agent) do |share|
        share.permission = :feedback
        share.shared_by = inbox.user
      end
    rescue ActiveRecord::RecordNotUnique
      CreativeShare.find_by!(creative: inbox, user: agent)
    end

    def available_name(inbox, name)
      candidate = name
      suffix = 1
      while Topics::ReservedName.reserved?(inbox, candidate) || inbox.topics.exists?(name: candidate)
        suffix += 1
        candidate = "#{name} (#{suffix})"
      end
      candidate
    end
  end
end
