# frozen_string_literal: true

module Collavre
  module PublicDocs
    # The template views a person gets inside the app, limited to what they can
    # read. Unlike the public address, the guide does not have to be public.
    class Reader
      Choice = Struct.new(:template, :nodes, :source) do
        def label
          TemplateSource.label(template)
        end
      end

      def initialize(creative, user)
        @creative, @user = creative.effective_origin(Set.new), user
      end

      # The templates to offer, the default one first.
      def choices
        @choices ||= Site.choices(@creative).filter_map do |template, nodes|
          source = TemplateSource.read(template) { template.has_permission?(@user, :read) }
          Choice.new(template, nodes, source) if source.present?
        end
      end

      def choice(template_id)
        choices.find { |choice| choice.template.id.to_s == template_id.to_s }
      end

      # The guide starts at the highest row the reader can reach from the
      # creative, so sharing one branch never reveals what is above it.
      def site(choice, page_id: nil)
        nodes = [ @creative, *reachable(choice.nodes.drop(1)) ]
        page = page_id ? page_below(nodes.last, page_id) : nodes[-2] || nodes.last
        Site.new(nodes.last, page, choice.template, user: @user) if page
      end

      private

      def page_below(root, id)
        rows = Creative.active.where(parent_id: root.id, origin_id: nil)
        Creatives::PermissionResolver.new(@user).visible(rows).find_by(id: id)
      end

      def reachable(ancestors)
        return [] if @creative.archived_at

        readable = Creatives::PermissionFilter.new(user: @user).readable_ids(ancestors.map(&:id))
        ancestors.take_while { |row| row.archived_at.nil? && readable.include?(row.id) }
      end
    end
  end
end
