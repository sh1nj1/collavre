# frozen_string_literal: true

module Collavre
  module PublicDocs
    class Site
      attr_reader :root, :page, :template

      def self.resolve(creative)
        path = [ creative, *creative.ancestors ]
        disabled = path.flat_map(&:disabled_context_ids)
        ids = path.flat_map(&:context_ids) - disabled
        return if ids.empty?

        templates = Creative.active.where(id: ids, origin_id: nil).select { |c| c.creative_type == "template" }.index_by(&:id)
        path.each_with_index do |node, depth|
          template = node.context_ids.filter_map { |id| templates[id] }.first
          next unless template
          return unless public_path?(path.take(depth + 1))

          return new(node, path[[ depth - 1, 0 ].max], template)
        end
        nil
      end

      def self.public_path?(nodes)
        nodes.none? { |c| c.archived_at || c.origin_id } &&
          Creatives::PermissionFilter.new(user: nil).all_readable?(nodes.map(&:id))
      end

      def initialize(root, page, template)
        @root, @page, @template = root, page, template
      end

      def source
        text = Nokogiri::HTML5.fragment(template.description.to_s)
        case text.text.strip.downcase
        when "default" then nil
        when "docs" then Collavre::Engine.root.join("app/views/collavre/creatives/docs.liquid").read
        else
          # A context link alone never publishes private template content.
          text.at_css("pre code, pre")&.text if template.publicly_readable?
        end
      end
    end
  end
end
