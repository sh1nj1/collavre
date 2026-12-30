# frozen_string_literal: true

module Collavre
  module InboxChat
    # Expand the local, Inbox-only typeahead only on explicit submission.
    class Candidates < Search::InboxSuggestions
      def call(exclude: nil)
        return [] if @terms.empty?

        records = Destinations.creatives(@user)
        topics = Destinations.topics(Topic.where(creative_id: records.reselect(:id)))
        topics = topics.or(Destinations.topics(@user.inbox_creative.topics))
        topics = topics.where.not(id: exclude) if exclude
        topic_rows(topics) + creative_matches(records).filter_map { |creative| row(creative) }.first(6)
      end

      private

      def topic_rows(topics)
        messages = matching_messages(topics).index_by(&:topic_id)
        hits = matching(topics, "name").or(topics.where(id: messages.keys))
          .includes(:creative).reorder(updated_at: :desc).limit(30)
        ranked(hits) { |t| "#{t.name} #{messages[t.id]&.content}" }.first(12).filter_map do |topic|
          row(topic.creative, topic, messages[topic.id])
        end
      end

      def row(creative, topic = nil, hit = nil)
        return unless Creatives::InboxConclusion.editable?(creative)

        recent = topic&.comments&.visible_to(@user)&.reorder(id: :desc)&.limit(2)&.to_a || []
        excerpt = [ hit, *recent ].compact.uniq.reject(&:private?).map { |c| Search::SourceText.comment(c).first(180) }.join(" · ")
        { creative_id: creative.id, creative: Search::SourceText.title(creative), topic_id: topic&.id,
          title: topic&.name, excerpt: excerpt.presence || Search::SourceText.creative(creative).first(240) }
      end
    end
  end
end
