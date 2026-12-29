# frozen_string_literal: true

module Collavre
  class CreativeSubtreeDestroyJob < ApplicationJob
    queue_as :default

    OUTCOME_TTL = 1.day

    # The broadcast is sent once, so a browser that was offline for it reads the
    # outcome here when it reconnects. nil while the job has not finished. The
    # ancestors may have changed since the job stored them, so they are read again.
    def self.outcome(user, job_id)
      stored = Rails.cache.read(outcome_key(user, job_id))
      return unless stored

      ids = Array(stored[:ancestors]).pluck(:id)
      stored.merge(ancestors: Creatives::AncestorProgress.new(user).call(ids))
    end

    def self.outcome_key(user, job_id)
      "collavre/creative_subtree_destroy/#{user.id}/#{job_id}"
    end

    def perform(creative_id, user_id)
      user = User.find_by(id: user_id)
      return unless user

      ids, ancestors = completed_outcome(user) || destroy_subtree(creative_id, user)
      notify(user, creative_id, ids, ancestors)
    rescue StandardError
      notify(user, creative_id, []) if user && !ids
      raise
    end

    private

    # A retry after the delete committed can no longer tell what it removed.
    def completed_outcome(user)
      outcome = self.class.outcome(user, job_id)
      outcome.values_at(:ids, :ancestors) if outcome && outcome[:ids].any?
    end

    def destroy_subtree(id, user)
      Current.set(user: user, authoritative_permissions: true) do
        Creative.transaction(requires_new: true) do
          creative = Creative.lock.find_by(id: id)
          return [ [ id ], [] ] unless creative
          return [ [], [] ] unless creative.destroyable_by?(user)

          ancestor_ids = []
          ids = Creatives::DestroyService.new(creative: creative, user: user, delete_with_children: true).call do |removing|
            ancestor_ids = surviving_ancestor_ids(removing)
          end
          raise ActiveRecord::Rollback unless ids.include?(id)

          [ ids, Creatives::AncestorProgress.new(user).call(ancestor_ids) ]
        end || [ [], [] ]
      end
    end

    # Every creative ProgressService can reach from the removed ones: parents of
    # links removed with their origin, and parents of links to those ancestors.
    # The page updates a link's row from the entry of the creative it names as its
    # origin, so a link gets an entry only when another link points to it.
    def surviving_ancestor_ids(removing)
      seen = removing.to_set
      affected = Set.new
      frontier = removing
      while frontier.any?
        reached = CreativeHierarchy.where(descendant_id: frontier).distinct.pluck(:ancestor_id).reject { |id| seen.include?(id) }
        seen.merge(reached)
        affected.merge(reached - frontier)
        links = Creative.where(origin_id: reached).pluck(:id, :origin_id)
        affected.merge(links.map(&:last))
        frontier = links.map(&:first).reject { |id| seen.include?(id) }
      end
      affected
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
