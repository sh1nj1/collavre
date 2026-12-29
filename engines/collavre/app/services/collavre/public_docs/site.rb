# frozen_string_literal: true

module Collavre
  module PublicDocs
    # A guide, the page of it to show, and the template that lays it out. Rows
    # are limited to what +user+ can read; nil is a signed-out reader.
    class Site
      attr_reader :root, :page, :template, :user

      # The default template is the first choice.
      def self.resolve(creative)
        template, nodes = choices(creative).first
        return unless template && public_path?(nodes)

        new(nodes.last, nodes[-2] || nodes.last, template)
      end

      # Every enabled template linked on +creative+ or above it, each with the
      # path from the creative up to the guide that links it. The nearest guide
      # comes first, and its templates follow the order of its context bar.
      def self.choices(creative)
        path = [ creative, *creative.ancestors ]
        ids = path.flat_map(&:context_ids) - path.flat_map(&:disabled_context_ids)
        return [] if ids.empty?

        templates = Creative.active.where(id: ids, origin_id: nil).select { |c| c.creative_type == "template" }.index_by(&:id)
        path.each_with_index.flat_map { |node, depth|
          linked(node, templates).map { |template| [ template, path.take(depth + 1) ] }
        }.uniq(&:first)
      end

      def self.linked(node, templates)
        ids = node.context_ids & templates.keys
        ids = node.ordered_context_ids & ids if ids.many?
        templates.values_at(*ids)
      end
      private_class_method :linked

      def self.public_path?(nodes)
        nodes.none? { |c| c.archived_at || c.origin_id } &&
          Creatives::PermissionFilter.new(user: nil).all_readable?(nodes.map(&:id))
      end

      # A link contributes its position and ID. Its active, readable source
      # supplies the content and descendants. Links normally point straight
      # to originals. Never follow a second, unchecked hop.
      def self.children(parent_ids, user)
        rows = Creative.active.where(parent_id: parent_ids)
        scope = rows.where(<<~SQL.squish)
          creatives.origin_id IS NULL OR EXISTS (
            SELECT 1 FROM creatives source WHERE source.id = creatives.origin_id
            AND source.archived_at IS NULL AND source.origin_id IS NULL
          )
        SQL
        Creatives::PermissionResolver.new(user).visible(scope).order(:sequence, :id)
      end

      def initialize(root, page, template, user: nil)
        @root, @page, @template, @user = root, page, template, user
      end

      # A context link alone never publishes private template content.
      def source
        TemplateSource.read(@template) { @template.publicly_readable? }
      end
    end
  end
end
