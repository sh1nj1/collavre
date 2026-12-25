module Collavre
  module Creatives
    class WorkspaceTreeBuilder
      # Use the same presentation for the initial tree, saves and broadcasts.
      def self.content(creative)
        origin = creative.effective_origin
        {
          content_id: origin.id,
          content_version: origin.updated_at.utc.iso8601(6),
          label: Collavre::HtmlText.label(origin.effective_description),
          snippet: origin.creative_snippet
        }
      end

      def initialize(user:, view_context:, expanded_ids: [])
        @user = user
        @view_context = view_context
        @expanded_ids = expanded_ids.map(&:to_s).to_set
        @children_index = ChildrenIndex.new(user: user, show_archived: false)
        @permission_rank = {}
      end

      def build(collection)
        entries = Array(collection).map { |creative| { creative: creative, ancestor_ids: Set.new, parent_ids: Set.new } }
        build_entries(entries)
      end

      private

      attr_reader :children_index, :expanded_ids, :user, :view_context

      def build_entries(entries)
        return [] if entries.empty?

        creatives = entries.map { |entry| entry.fetch(:creative) }.uniq(&:id)
        prepare_level(creatives, entries)
        child_entries_by_parent = entries.to_h do |entry|
          creative = entry.fetch(:creative)
          children = expanded?(creative) ? children_index.children_for(creative) : []
          path = entry.fetch(:ancestor_ids).dup.add(creative.id)
          parents = entry.fetch(:parent_ids).dup.add(creative.parent_id)
          child_entries = children.filter_map do |child|
            { creative: child, ancestor_ids: path, parent_ids: parents } unless path.include?(child.id)
          end
          [ entry.object_id, child_entries ]
        end
        child_nodes = build_entries(child_entries_by_parent.values.flatten)
        next_child_node = child_nodes.each

        entries.map do |entry|
          creative = entry.fetch(:creative)
          node(
            creative,
            has_children: has_children?(entry),
            children: child_entries_by_parent.fetch(entry.object_id).map { next_child_node.next }
          )
        end
      end

      def node(creative, has_children:, children:)
        {
          id: creative.id,
          parent_id: creative.parent_id,
          **self.class.content(creative),
          can_comment: allowed?(creative, :feedback),
          can_write: allowed?(creative, :write) && !creative.effective_origin.read_only_source?,
          url: view_context.collavre.creatives_path(id: creative.id),
          has_children: has_children,
          children: children
        }
      end

      # Only an origin that already parents a row on this path can point back into it.
      def possible_cycle?(entry)
        creative = entry.fetch(:creative)
        origin_id = creative.effective_origin.id
        creative.parent_id == origin_id || entry.fetch(:parent_ids).include?(origin_id)
      end

      def has_children?(entry)
        creative = entry.fetch(:creative)
        return children_index.has_children?(creative) unless possible_cycle?(entry)

        children_index.child_ids(creative).any? { |id| id != creative.id && !entry.fetch(:ancestor_ids).include?(id) }
      end

      def expanded?(creative)
        expanded_ids.include?(creative.id.to_s)
      end

      def prepare_level(creatives, entries)
        ActiveRecord::Associations::Preloader.new(records: creatives, associations: :origin).call
        preload_permissions(creatives)
        expanded, collapsed = creatives.partition { |creative| expanded?(creative) }
        cyclic = entries.filter_map { |entry| entry.fetch(:creative) if possible_cycle?(entry) }
        children_index.index((expanded + cyclic).uniq(&:id))
        children_index.index_presence(collapsed)
        children_index.load(expanded)
      end

      def preload_permissions(creatives)
        pending = creatives.reject { |creative| @permission_rank.key?(creative.id) }
        return if pending.empty?

        ranks = PermissionFilter.new(user: user).ranks_for(pending.map(&:id))
        pending.each { |creative| @permission_rank[creative.id] = ranks[creative.id] }
      end

      def allowed?(creative, permission)
        rank = @permission_rank[creative.id]
        rank.present? && rank >= CreativeShare.permissions.fetch(permission.to_s)
      end
    end
  end
end
