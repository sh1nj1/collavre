# frozen_string_literal: true

class RecomputeAttachmentProgress < ActiveRecord::Migration[8.1]
  def up
    files = Collavre::Creative.where("data->>'kind' = ?", "attachment").pluck(:id)
    parents = parents_of(files)
    first_pass = true
    # Repair stored averages without firing historical completion workflows.
    while parents.any?
      changed = []
      parents.find_each do |parent|
        next if first_pass && parent.children.active.includes(:origin).any?(&:counts_toward_progress?)

        progress = Collavre::Creatives::ProgressService.new(parent).progress_from_children
        next if (parent.progress - progress).abs <= 0.0001

        parent.update_columns(progress: progress)
        changed << parent.id
      end
      first_pass = false
      parents = parents_of(changed)
    end
  end

  def down
    # Derived progress cannot be restored to its previous value.
  end

  private

  def parents_of(ids)
    creatives = Collavre::Creative
    placements = ids.to_set
    while ids.any?
      ids = creatives.where(origin_id: ids).pluck(:id) - placements.to_a
      placements.merge(ids)
    end

    parent_ids = creatives.active.where(id: placements.to_a).select(:parent_id)
    creatives.active.where(id: parent_ids, origin_id: nil)
  end
end
