# frozen_string_literal: true

class RepairAttachmentHierarchies < ActiveRecord::Migration[8.1]
  def up
    # A nested save during attachment creation skipped closure_tree entirely.
    # Rebuild from parent_id, preserving all explicit grants and denials.
    missing = Collavre::Creative.where(<<~SQL)
      NOT EXISTS (
        SELECT 1 FROM creative_hierarchies h
        WHERE h.descendant_id = creatives.id AND h.ancestor_id = creatives.id
      )
    SQL
    missing.where(id: Collavre::Creative.joins(:files_attachments).select(:id)).find_each(&:rebuild!)
  end

  def down
    # Restoring missing paths is a data repair.
  end
end
