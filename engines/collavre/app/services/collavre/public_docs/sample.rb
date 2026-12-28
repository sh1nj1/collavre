# frozen_string_literal: true

module Collavre
  module PublicDocs
    # Lays out sample data the way Page lays out a real guide.
    class Sample
      HEADING = /\Ah([1-6])\z/

      def initialize(data, link, view)
        @data, @link, @view = data, link, view
      end

      # Page 0 is the root. Anything unknown opens the first page.
      def assigns(page_id)
        titles = [ @data["title"], *@data["pages"].pluck("title") ]
        root, *pages = titles.each_with_index.map { |title, id| page(id, title) }
        index = page_id.to_s.match?(/\A\d{1,2}\z/) && titles[page_id.to_i] ? page_id.to_i : 1
        content = { "description" => "<p>#{ERB::Util.html_escape(titles[index])}</p>", "rich" => false }
        Page.compose(root, pages, index, index.zero? ? [] : sections(@data["pages"][index - 1]["body"]), content)
      end

      private

      def page(id, title)
        { "id" => id, "label" => title, "level" => id.zero? ? 0 : 1, "url" => @link.call(id), "has_children" => true }
      end

      # Each heading opens a section; the blocks up to the next one are its content.
      def sections(markdown)
        level = 1
        chunks(markdown).each_with_index.map do |nodes, index|
          heading = heading_level(nodes.first)
          level = heading if heading
          section(100 + index, nodes.map(&:to_html).join, heading || (level + 1), heading.present?)
        end
      end

      def chunks(markdown)
        nodes = Nokogiri::HTML5.fragment(MarkdownConverter.markdown_to_html(markdown)).children.reject(&:blank?)
        nodes.chunk_while { |before, after| !heading_level(before) && !heading_level(after) }
      end

      # The page title is level 1, so sections start at 2.
      def heading_level(node)
        node.name[HEADING, 1]&.to_i&.clamp(2, 6)
      end

      def section(id, html, level, has_children)
        { "id" => id, "label" => @view.public_html_title(html), "level" => level, "url" => "#c-#{id}",
          "has_children" => has_children, "description" => html, "rich" => Page.rich?(html) }
      end
    end
  end
end
