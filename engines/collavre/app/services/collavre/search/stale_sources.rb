# frozen_string_literal: true

module Collavre
  module Search
    # Finds sources whose entries are missing, marked stale, or older than the row.
    class StaleSources
      def self.ids(kind, limit:, before_id: nil)
        source = stale(kind)
        source = source.where(id: ...before_id) if before_id
        source.reorder(id: :desc).limit(limit).pluck(:id)
      end

      # A source claimed by an indexer that then failed has a chunk 0 without a digest.
      def self.never_indexed?(kind)
        stale(kind).where("e.id IS NULL OR e.digest = ''").exists?
      end

      # Every indexed source has a chunk 0, even when it has no text.
      def self.stale(kind)
        case kind
        when "creative"
          Creative.where(origin_id: nil)
                  .joins("LEFT JOIN search_entries e ON e.creative_id = creatives.id AND e.chunk_index = 0")
                  .where("e.source_updated_at IS NULL OR e.source_updated_at < creatives.updated_at")
        when "comment"
          Comment.where.not(content: Comment::STREAMING_PLACEHOLDER_CONTENT)
                 .joins("LEFT JOIN search_entries e ON e.comment_id = comments.id AND e.chunk_index = 0")
                 .where("e.source_updated_at IS NULL OR e.source_updated_at < comments.updated_at")
        else raise ArgumentError, "unknown search source: #{kind}"
        end
      end
      private_class_method :stale
    end
  end
end
