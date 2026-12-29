# frozen_string_literal: true

module Collavre
  class CreativeSubtreeDestroyJob < ApplicationJob
    queue_as :default

    def perform(creative_id, user_id)
      user = User.find_by(id: user_id)
      return unless user

      ids = destroy_subtree(creative_id, user)
      notify(user, creative_id, ids)
    rescue StandardError
      notify(user, creative_id, []) if user && !ids
      raise
    end

    private

    def destroy_subtree(id, user)
      Current.set(user: user, authoritative_permissions: true) do
        Creative.transaction do
          creative = Creative.lock.find_by(id: id)
          return [ id ] unless creative
          return [] unless creative.destroyable_by?(user)

          ids = Creatives::DestroyService.new(creative: creative, user: user, delete_with_children: true).call
          raise ActiveRecord::RecordNotDestroyed unless ids.include?(id)

          ids
        end
      end
    end

    def notify(user, id, ids)
      Turbo::StreamsChannel.broadcast_action_to(
        [ user, :creative_tree ], action: :creative_subtree_result, target: "creatives",
        attributes: { data: { id: id, ids: ids }.to_json }
      )
    end
  end
end
