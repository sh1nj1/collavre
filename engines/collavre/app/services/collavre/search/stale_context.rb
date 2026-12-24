# frozen_string_literal: true

module Collavre
  module Search
    # Marks entries whose context names a changed title, for the next sweep.
    # Marking instead of reindexing lets a title that autosaves on every pause
    # cost one refresh of its chat history rather than one per save.
    class StaleContext
      def self.creative(id)
        below = CreativeHierarchy.where(ancestor_id: id, generations: 1..SourceText::ANCESTORS).select(:descendant_id)
        mark(SearchEntry.where(creative_id: below))
        mark(SearchEntry.where(comment_id: Comment.where(creative_id: id).select(:id)))
      end

      def self.topic(id)
        mark(SearchEntry.where(comment_id: Comment.where(topic_id: id).select(:id)))
      end

      def self.mark(entries)
        entries.where.not(source_updated_at: nil).update_all(source_updated_at: nil)
      end
      private_class_method :mark
    end
  end
end
