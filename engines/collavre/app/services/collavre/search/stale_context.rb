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

      # Locks first: a plain UPDATE would skip an entry that looks stale already
      # while an indexer holding its lock is about to store the old context.
      def self.mark(entries)
        SearchEntry.transaction do
          rows = entries.order(:id).lock.pluck(:id, :source_updated_at)
          fresh = rows.filter_map { |id, source_updated_at| id if source_updated_at }
          SearchEntry.where(id: fresh).update_all(source_updated_at: nil) if fresh.any?
        end
      end
      private_class_method :mark
    end
  end
end
