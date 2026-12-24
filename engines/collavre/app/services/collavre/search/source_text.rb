# frozen_string_literal: true

module Collavre
  module Search
    # The text a source is searched by. Chunk sizes and context match the
    # evaluation that chose this design, so its scores stay comparable.
    module SourceText
      CHUNK_STEP = 1300
      # Longer than the step, so a word on a boundary is whole in one chunk.
      CHUNK_LENGTH = 1400
      ANCESTORS = 2
      TITLE_LENGTH = 60
      BLOCKS = "address, article, blockquote, br, dd, div, dl, dt, figure, h1, h2, h3, h4, h5, h6, hr, li, ol, p, pre, table, td, th, tr, ul"
      # Comments are Markdown: only real markup goes, so `Array<String>` stays.
      COMMENT_TAGS = %r{</?(?:a|b|blockquote|br|code|details|div|em|h[1-6]|hr|i|img|li|ol|p|pre|span|strong|summary|table|tbody|td|th|thead|tr|u|ul|video)(?:\s[^<>]*)?/?>}i

      module_function

      # Blocks are separated first: dropping `<p>a</p><p>b</p>` tags alone
      # would join the words of neighbouring paragraphs.
      def creative(creative)
        fragment = Nokogiri::HTML5.fragment(creative.effective_description)
        fragment.css("script, style").remove
        fragment.css(BLOCKS).each do |node|
          node.add_previous_sibling(" ")
          node.add_next_sibling(" ")
        end
        fragment.text.squish
      end

      def comment(comment)
        return "" if comment.waiting_notice?

        comment.content.to_s.gsub(COMMENT_TAGS, " ").squish
      end

      def creative_context(creative)
        ids = CreativeHierarchy.where(descendant_id: creative.id, generations: 1..ANCESTORS)
                               .order(generations: :desc).pluck(:ancestor_id)
        ancestors = Creative.where(id: ids).includes(:origin).index_by(&:id)
        join(ids.filter_map { |id| ancestors[id] }.map { |ancestor| title(ancestor) })
      end

      def comment_context(comment)
        join([ title(comment.creative), comment.topic&.name ])
      end

      def title(creative)
        cut_title(creative(creative))
      end

      def cut_title(text) = text.first(TITLE_LENGTH)

      # At least one chunk, so a source without text still counts as indexed.
      def chunks(text)
        return [ text ] if text.length <= CHUNK_LENGTH

        (0...text.length).step(CHUNK_STEP).map { |start| text[start, CHUNK_LENGTH] }
      end

      def join(parts) = parts.compact_blank.join(" > ")
    end
  end
end
