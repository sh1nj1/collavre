# frozen_string_literal: true

module Collavre
  module AiAgent
    # A revision is opt-in. Bind the opening line to this request and snapshot
    # so copying an earlier answer cannot overwrite a newer version.
    class SubTopicRevision
      OPENING = /\A<!-- revise-source:([a-f0-9]{16}) -->\r?\n/
      CLOSING = /\r?\n<!-- end-source -->\r?\n/

      def self.marker(request, anchor, agent)
        return unless agent && anchor.user_id == agent.id && anchor.content.present?
        return if request.review_type_question?
        return if request.private? || request.review_message? || request.creative_quote?
        return if anchor.content.length > SubTopicContext::MESSAGE_LIMIT

        digest = Digest::SHA256.hexdigest([ request.id, request.topic_id, anchor.id, anchor.content ].join(":"))
        "<!-- revise-source:#{digest.first(16)} -->"
      end

      def self.apply(text, task:, agent:, run_options: nil)
        opening = OPENING.match(text)
        return text unless opening && task

        content, _, reply = opening.post_match.partition(CLOSING)
        return text if content.blank? || reply.blank?

        applied = new(task, agent).update(opening[1], content, run_options)
        applied ? reply : I18n.t("collavre.ai_agent.sub_topic.revision_skipped")
      end

      def initialize(task, agent)
        @task = task
        @agent = agent
      end

      def update(token, content, run_options)
        Comment.transaction do
          topic = Topic.lock.find_by(id: @task.topic_id, creative_id: @task.creative_id)
          next unless topic&.sub_topic? && !topic.archived? && @task.agent_id == @agent.id

          request = Comment.public_only.lock.find_by(id: delivered_comment_id, topic: topic, creative_id: topic.creative_id)
          anchor = Comment.public_only.lock.find_by(id: topic.anchor_comment_id, topic_id: topic.parent_topic_id,
                                                    creative_id: topic.creative_id)
          next unless request && anchor && self.class.marker(request, anchor, @agent) == "<!-- revise-source:#{token} -->"

          ReviewHandler.new(request, @agent).record_revision(anchor, content, @task, run_options)
        end
      end

      private

      # A queued turn can be re-anchored to a newer comment: the payload moves,
      # the column keeps the comment the task was created for. The marker was
      # issued for the delivered one.
      def delivered_comment_id
        @task.trigger_event_payload&.dig("comment", "id") || @task.trigger_comment_id
      end
    end
  end
end
