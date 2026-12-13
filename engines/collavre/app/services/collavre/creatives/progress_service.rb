require "set"

module Collavre
  module Creatives
    class ProgressService
      # Files supply progress only when there are no active work children.
      def self.progress_children(children)
        work = children.select(&:counts_toward_progress?)
        work.empty? ? children.select(&:progress_attachment?) : work
      end

      def initialize(creative)
        @creative = creative
      end

      def update_progress_from_children!
        creative.update(progress: progress_from_children)
      end

      def progress_from_children
        rollup(creative.children.active.includes(:origin))
      end

      def update_parent_progress!(visited_ids = Set.new)
        return if visited_ids.include?(creative.id)
        visited_ids.add(creative.id)

        creative.linked_creatives.find_each do |linked|
          # Linked creatives delegate progress to origin.
          # We don't update them directly (forbidden by validation).
          # We must ensure their PARENTS are updated.
          # Recurse with visited_ids to prevent cycles.
          ProgressService.new(linked).update_parent_progress!(visited_ids)
        end
        parent = creative.parent
        return unless parent

        begin
          parent.reload
        rescue ActiveRecord::RecordNotFound
          return
        end
        new_progress = rollup(parent.children.active)

        # Avoid infinite recursion
        if (parent.progress - new_progress).abs > 0.0001
          parent.update(progress: new_progress)
        end
      end

      def progress_for_tags(tag_ids, user)
        return creative.progress if tag_ids.blank?
        return nil if creative.archived?

        tag_ids = Array(tag_ids).map(&:to_s)
        visible_children = self.class.progress_children(creative.children_with_permission(user).reject(&:archived?))
        child_values = visible_children.map do |child|
          self.class.new(child).progress_for_tags(tag_ids, user)
        end.compact

        if child_values.any?
          child_values.sum.to_f / child_values.size
        else
          own_label_ids = creative.tags.pluck(:label_id).map(&:to_s)
          if (own_label_ids & tag_ids).any?
            visible_children.any? ? 1.0 : creative.progress
          end
        end
      end

      # `tagged_ids` should be a Set of creative IDs tagged with the plan.
      def progress_for_plan(tagged_ids)
        return nil if creative.archived?

        children = self.class.progress_children(creative.children.active)
        child_values = children.map do |child|
          self.class.new(child).progress_for_plan(tagged_ids)
        end.compact

        if child_values.any?
          child_values.sum.to_f / child_values.size
        elsif tagged_ids.include?(creative.id)
          children.any? ? 1.0 : creative.progress
        end
      end

      private

      attr_reader :creative

      # Ruby, not SQL AVG: linked creatives delegate progress to their origin.
      def rollup(children)
        counted = self.class.progress_children(children)
        counted.any? ? counted.map(&:progress).sum.to_f / counted.size : 0
      end
    end
  end
end
