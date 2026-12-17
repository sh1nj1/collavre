module Collavre
  class Creative < ApplicationRecord
    module SubtreeMove
      # closure_tree 9.8 calls rebuild! recursively on every move. Preserve
      # internal paths and replace only paths crossing the subtree boundary.
      # Leave creation, explicit repairs and numeric ordering to the gem.
      def _ct_after_save
        return super if @was_new_record || !saved_change_to_parent_id? || _ct.order_is_numeric?

        _ct.with_advisory_lock(self) do
          return super unless hierarchy_class.exists?(ancestor_id: id, descendant_id: id)

          if parent_id && hierarchy_class.exists?(ancestor_id: id, descendant_id: parent_id)
            errors.add(:parent_id, :invalid)
            raise ActiveRecord::RecordInvalid, self
          end

          replace_external_paths
          ancestor_hierarchies.reload
          self_and_ancestors.reload
        end
        true
      end

      private

      def replace_external_paths
        ancestors = hierarchy_class.where(descendant_id: id).where.not(ancestor_id: id).select(:ancestor_id)
        subtree = hierarchy_class.where(ancestor_id: id).select(:descendant_id)
        hierarchy_class.where(ancestor_id: ancestors, descendant_id: subtree).delete_all
        return unless parent_id

        _ct.connection.execute <<~SQL
          INSERT INTO creative_hierarchies (ancestor_id, descendant_id, generations)
          SELECT above.ancestor_id, below.descendant_id, above.generations + below.generations + 1
          FROM creative_hierarchies above CROSS JOIN creative_hierarchies below
          WHERE above.descendant_id = #{Integer(parent_id)} AND below.ancestor_id = #{Integer(id)}
        SQL
      end
    end
  end
end
