# frozen_string_literal: true

module Collavre
  module Creatives
    # The prompts a reader can insert from linked contexts: the context itself
    # and everything below it, in tree order, following links and skipping
    # archived branches. Every link followed and every prompt returned is
    # authorized on its own, so a chain is only as readable as each of its hops.
    #
    # Only ids are loaded, one query per link depth, because a linked context
    # may be a large document; callers fetch the bodies they need.
    class PromptIndex
      Node = Data.define(:id, :parent_id, :origin_id, :sequence, :archived_at, :kind)
      COLUMNS = [ :id, :parent_id, :origin_id, :sequence, :archived_at, Arel.sql("creatives.data ->> 'kind'") ].freeze
      SUBTREES = "creatives.id IN (SELECT descendant_id FROM creative_hierarchies WHERE ancestor_id IN (?))"

      def initialize(user)
        @user = user
      end

      # context id => ids of the prompts it reaches, keyed in the given order.
      def by_context(context_ids)
        load_nodes(context_ids)
        context_ids.index_with { |id| collect(id, Set.new, []) }
      end

      private

      def load_nodes(pending)
        @nodes = {}
        until pending.empty?
          loaded = Creative.where(SUBTREES, pending).pluck(*COLUMNS).map { |row| Node.new(*row) }
          loaded.each { |node| @nodes[node.id] = node }
          pending = loaded.filter_map(&:origin_id).uniq - @nodes.keys
        end
        @children = @nodes.values.sort_by { |node| [ node.sequence.to_i, node.id ] }.group_by(&:parent_id)
        @readable_ids = readable_ids
      end

      def readable_ids
        ids = @nodes.values.filter_map { |node| node.id if node.origin_id || node.kind == "prompt" }
        return Set.new if ids.empty?

        PermissionResolver.new(@user).visible(Creative.where(id: ids)).pluck(:id).to_set
      end

      # +seen+ ends link cycles and keeps a prompt reached twice from repeating.
      def collect(id, seen, found)
        node = @nodes[id]
        return found if node.nil? || node.archived_at || !seen.add?(id)

        if node.origin_id
          collect(node.origin_id, seen, found) if @readable_ids.include?(id)
        else
          found << id if node.kind == "prompt" && @readable_ids.include?(id)
          @children.fetch(id, []).each { |child| collect(child.id, seen, found) }
        end
        found
      end
    end
  end
end
