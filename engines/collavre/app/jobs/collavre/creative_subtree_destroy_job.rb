# frozen_string_literal: true

module Collavre
  class CreativeSubtreeDestroyJob < ApplicationJob
    queue_as :default

    OUTCOME_TTL = 1.day

    # The broadcast is sent once, so a browser that was offline for it reads the
    # outcome here when it reconnects. nil while the job has not finished.
    def self.outcome(user, job_id)
      Rails.cache.read(outcome_key(user, job_id))
    end

    def self.outcome_key(user, job_id)
      "collavre/creative_subtree_destroy/#{user.id}/#{job_id}"
    end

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
      result = { id: id, ids: ids, job_id: job_id, ancestors: ancestors }
      # Stored first: a browser reconnecting in between finds it in one or the other.
      Rails.cache.write(self.class.outcome_key(user, job_id), result, expires_in: OUTCOME_TTL)
      Turbo::StreamsChannel.broadcast_action_to(
        [ user, :creative_tree ], action: :creative_subtree_result, target: "creatives",
        attributes: { data: result.to_json }
      )
    end
  end
end
