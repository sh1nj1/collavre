# frozen_string_literal: true

module Collavre
  module Search
    # Makes one source's entries match its current row. Safe to repeat, and
    # locks the source so a slower, older run cannot overwrite a newer one.
    class SourceIndexer
      # A changed title marks the entries that use it as context in the same
      # transaction: once the new text is stored, no later run sees the change.
      def self.creative(id)
        refresh(Sources.creatives, id, SearchEntry.where(creative_id: id)) do |creative, head|
          text = SourceText.creative(creative)
          title_changed = head.digest.empty? || SourceText.cut_title(head.body) != SourceText.cut_title(text)
          StaleContext.creative(id) if title_changed
          [ text, SourceText.creative_context(creative) ]
        end
      end

      def self.comment(id)
        refresh(Sources.comments, id, SearchEntry.where(comment_id: id)) do |comment, _head|
          [ SourceText.comment(comment), SourceText.comment_context(comment) ]
        end
      end

      # The entries are locked before the block reads any context, and a new
      # source gets a committed, stale chunk 0 first. So a rename either is
      # already visible to the block, or finds the entries and marks them after
      # this run commits. The row is locked before asking whether it still belongs
      # in the index, so an edit cannot bring it back while its entries are removed.
      def self.refresh(sources, id, entries)
        sources.uncached do
          return unless claim(sources, id, entries)

          sources.transaction do
            source = sources.klass.lock.find_by(id: id)
            existing = entries.lock.order(:id).index_by(&:chunk_index)
            next entries.delete_all unless source && sources.exists?(id: id)
            next unless existing[0]

            write(entries, existing, *yield(source, existing[0]), source.updated_at)
          end
        end
      end
      private_class_method :refresh

      def self.claim(sources, id, entries)
        return true if entries.exists?(chunk_index: 0)
        return false unless sources.exists?(id: id)

        entries.insert_all([ { chunk_index: 0, digest: "" } ])
        true
      rescue ActiveRecord::InvalidForeignKey
        false # the source was deleted meanwhile
      end
      private_class_method :claim

      # Unchanged chunks keep their digest and row, so their embeddings stay valid.
      def self.write(entries, existing, text, context, source_updated_at)
        chunks = SourceText.chunks(text)
        chunks.each_with_index do |body, index|
          entry = existing[index] || entries.new(chunk_index: index)
          digest = Digest::SHA256.hexdigest("#{context}\n#{body}")
          entry.update!(body: body, context: context, digest: digest, source_updated_at: source_updated_at)
        end
        entries.where(chunk_index: chunks.size..).delete_all
      end
      private_class_method :write
    end
  end
end
