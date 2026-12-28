# frozen_string_literal: true

module Collavre
  module PublicDocs
    # A made-up guide that shows a template no public guide uses yet.
    class Sample
      def self.assigns(page_id, link)
        new(link).assigns(page_id)
      end

      def initialize(link)
        @link = link
        @copy = I18n.t("collavre.public_docs.preview.sample")
      end

      # Page 0 is the root. Anything unknown opens the first page.
      def assigns(page_id)
        pages = @copy[:pages].each_with_index.map { |label, index| page(index + 1, label, 1) }
        index = page_id.to_s.match?(/\A[0-#{pages.size}]\z/) ? page_id.to_i : 1
        label = [ @copy[:title], *@copy[:pages] ][index]
        Page.compose(page(0, @copy[:title], 0), pages, index, sections, body(label))
      end

      private

      def page(id, label, level)
        { "id" => id, "label" => label, "level" => level, "url" => @link.call(id), "has_children" => true }
      end

      def sections
        @copy[:sections].each_with_index.flat_map do |label, index|
          id = 100 + (index * 2)
          [ section(id, label, 2, true), section(id + 1, @copy[:text], 3, false) ]
        end
      end

      def section(id, label, level, has_children)
        { "id" => id, "label" => label, "level" => level, "url" => "#c-#{id}",
          "has_children" => has_children, **body(label) }
      end

      def body(text)
        { "description" => "<p>#{ERB::Util.html_escape(text)}</p>", "rich" => false }
      end
    end
  end
end
