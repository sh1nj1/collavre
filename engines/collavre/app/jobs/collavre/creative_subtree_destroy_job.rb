# frozen_string_literal: true

module Collavre
  class CreativeSubtreeDestroyJob < ApplicationJob
    queue_as :default

    def perform(creative_id, user_id)
      user = User.find_by(id: user_id)
      return unless user

      ids, ancestors = destroy_subtree(creative_id, user)
      notify(user, creative_id, ids, ancestors)
    rescue StandardError
      notify(user, creative_id, []) if user && !ids
      raise
    end

    private

    def destroy_subtree(id, user)
      Current.set(user: user, authoritative_permissions: true) do
        Creative.transaction(requires_new: true) do
          creative = Creative.lock.find_by(id: id)
          return [ [ id ], [] ] unless creative
          return [ [], [] ] unless creative.destroyable_by?(user)

          creative_ancestors = creative.ancestors.select { |a| a.has_permission?(user, :read) }.map(&:id)
          ids = Creatives::DestroyService.new(creative: creative, user: user, delete_with_children: true).call
          raise ActiveRecord::Rollback unless ids.include?(id)

          ancestors = Creative.where(id: creative_ancestors).map { |a| { id: a.id, progress: a.progress } }
          [ ids, ancestors ]
        end || [ [], [] ]
      end
    end

    def notify(user, id, ids, ancestors = nil)
      Turbo::StreamsChannel.broadcast_action_to(
        [ user, :creative_tree ], action: :creative_subtree_result, target: "creatives",
        attributes: { data: { id: id, ids: ids, job_id: job_id, ancestors: ancestors }.to_json }
      )
    end
  end
end
