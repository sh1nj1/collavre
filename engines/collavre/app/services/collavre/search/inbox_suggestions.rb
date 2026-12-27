# frozen_string_literal: true

module Collavre
  module Search
    # A draft is not a submitted search. Use only its keywords locally, never
    # pass them to the optional embedding provider or save them as a message.
    class InboxSuggestions
      LIMIT = 3

      def initialize(user, tokens)
        @user = user
        @terms = Array.wrap(tokens).grep(String).first(5).map { |word| word.first(40).downcase }
          .select { |word| word.match?(/\A[[:alnum:]]{2,}\z/) }.uniq
      end

      def call
        return [] if @terms.empty?

        conversations = topic_matches
        return conversations if conversations.length == LIMIT

        records = Creatives::PermissionResolver.new(@user).visible(Creative.active.where(origin_id: nil))
        matches = creative_matches(records.where.not(id: Creative.inboxes.select(:id)))
        conversations + matches.first(LIMIT - conversations.length).map do |creative|
          { creative_id: creative.id, title: SourceText.title(creative), date: creative.updated_at.to_date }
        end
      end

      private

      def matching(scope, column)
        @terms.map { |term| scope.where("LOWER(#{column}) LIKE ?", "%#{term}%") }.reduce(:or)
      end

      def creative_matches(records)
        if Hybrid.enabled?
          hits = matching(SearchEntry.where.not(creative_id: nil), "body")
          records = records.where(id: hits.select(:creative_id))
        else
          records = matching(records, "description")
        end
        ranked(records.reorder(updated_at: :desc, id: :desc).limit(15)) { |row| SourceText.creative(row) }
      end

      def topic_matches
        inbox = @user.inbox_creative
        topics = inbox.topics.active.where(system_kind: nil, session_id: nil, parent_topic_id: nil)
          .where.not(name: [ Creative::MAIN_TOPIC_NAME, Creative::SYSTEM_TOPIC_NAME ])
        messages = matching_messages(inbox, topics).index_by(&:topic_id)
        candidates = matching(topics, "name").or(topics.where(id: messages.keys))
          .reorder(updated_at: :desc, id: :desc).limit(20)
        ranked(candidates) { |topic| "#{topic.name} #{messages[topic.id]&.content}" }.first(LIMIT).map do |topic|
          message = messages[topic.id]
          { topic_id: topic.id, title: topic.name, date: (message || topic).updated_at.to_date,
            excerpt: message && SourceText.comment(message).truncate(72) }
        end
      end

      def matching_messages(inbox, topics)
        visible = Sources.comments.visible_to(@user).where(creative_id: inbox.id, topic_id: topics.reselect(:id).reorder(nil))
        matching(visible, "comments.content").reorder(updated_at: :desc, id: :desc)
          .limit(30).to_a.uniq(&:topic_id)
      end

      def ranked(records)
        records.filter_map do |record|
          text = yield(record).downcase
          score = @terms.count { |term| text.include?(term) }
          [ -score, -record.updated_at.to_f, -record.id, record ] if score.positive?
        end.sort.map(&:last)
      end
    end
  end
end
