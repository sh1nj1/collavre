# frozen_string_literal: true

module Collavre
  module Search
    # Finds sources whose entries are missing, marked stale, or older than the row.
    class StaleSources
      KINDS = %w[creative comment].freeze
      STALE_SQL = "search_entries.source_updated_at IS NULL OR search_entries.source_updated_at < %s.updated_at"

      def self.ids(kind, limit:, before_id: nil)
        source = scope(kind)
        table = source.table_name
        source = source.where(id: ...before_id) if before_id
        # Every indexed source has a chunk 0, even when it has no text.
        source.joins("LEFT JOIN search_entries ON search_entries.#{kind}_id = #{table}.id AND search_entries.chunk_index = 0")
              .where(format(STALE_SQL, table))
              .reorder(id: :desc).limit(limit).pluck(:id)
      end

      def self.scope(kind)
        case kind
        when "creative" then Creative.where(origin_id: nil)
        when "comment" then Comment.where.not(content: Comment::STREAMING_PLACEHOLDER_CONTENT)
        else raise ArgumentError, "unknown search source: #{kind}"
        end
      end
      private_class_method :scope
    end
  end
end
