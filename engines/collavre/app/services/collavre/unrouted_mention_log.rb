# frozen_string_literal: true

module Collavre
  # Records mentions that look like calls but reached nobody, so missed handoffs
  # can be counted. Logs ids and counts only: an unresolved "name" can be any
  # stretch of a private message.
  module UnroutedMentionLog
    def self.record(content, comment_id:, author_id:)
      unrouted = MentionParser.unrouted(content)
      agent_ids = unrouted.agent_ids - [ author_id ]
      return if agent_ids.empty? && unrouted.unresolved_count.zero?

      Rails.logger.info(
        "[UnroutedMention] comment_id=#{comment_id} agent_ids=#{agent_ids.join(',')} " \
        "unresolved=#{unrouted.unresolved_count}"
      )
    rescue StandardError => e
      # Diagnostics must never cost the message its dispatch.
      Rails.logger.warn("[UnroutedMention] failed comment_id=#{comment_id}: #{e.class}")
    end
  end
end
