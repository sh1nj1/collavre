# frozen_string_literal: true

module Collavre
  module Search
    # Makes one source's entries match its current row. Safe to repeat, and
    # locks the source so a slower, older run cannot overwrite a newer one.
    class SourceIndexer
      # A changed title marks the entries that use it as context in the same
      # transaction: once the new text is stored, no later run sees the change.
      def self.creative(id)
        with_source(Creative, id) do |creative|
          next if creative.origin_id

          entries = SearchEntry.where(creative_id: id)
          previous = entries.lock.find_by(chunk_index: 0)&.body
          text = SourceText.creative(creative)
          write(entries, text, SourceText.creative_context(creative), creative.updated_at)
          StaleContext.creative(id) if previous && previous.first(SourceText::TITLE_LENGTH) != text.first(SourceText::TITLE_LENGTH)
        end
      end

      def self.comment(id)
        with_source(Comment, id) do |comment|
          # A streaming reply is indexed when its final text is saved.
          next if comment.content == Comment::STREAMING_PLACEHOLDER_CONTENT

          entries = SearchEntry.where(comment_id: id)
          write(entries, SourceText.comment(comment), SourceText.comment_context(comment), comment.updated_at)
        end
      end

      def self.with_source(model, id)
        model.uncached do
          model.transaction do
            source = model.lock.find_by(id: id)
            yield source if source
          end
        end
      end
      private_class_method :with_source

      # Unchanged chunks keep their digest and row, so their embeddings stay valid.
      def self.write(entries, text, context, source_updated_at)
        existing = entries.lock.index_by(&:chunk_index)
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
