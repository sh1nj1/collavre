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

          ancestor_ids = []
          ids = Creatives::DestroyService.new(creative: creative, user: user, delete_with_children: true).call do |removing|
            ancestor_ids = surviving_ancestor_ids(removing, user)
          end
          raise ActiveRecord::Rollback unless ids.include?(id)

          [ ids, Creative.where(id: ancestor_ids).map { |ancestor| ancestor_outcome(ancestor, user) } ]
        end || [ [], [] ]
      end
    end

    # Every creative ProgressService can reach from the removed ones: parents of
    # links removed with their origin, and parents of links to those ancestors.
    # The page updates a link's row from the entry of the creative it names as its
    # origin, so a link gets an entry only when another link points to it.
    def surviving_ancestor_ids(removing, user)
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
      Creatives::PermissionFilter.new(user: user).readable_ids(affected)
    end

    # A parent that lost its last visible child becomes toggleable, so a number
    # alone would leave its rollup percentage on screen. A link keeps its children
    # and its source on its origin.
    def ancestor_outcome(ancestor, user)
      progress = ancestor.progress || 0
      origin = ancestor.effective_origin
      children = origin.children.where(archived_at: nil).pluck(:id)
      control = I18n.with_locale(user.locale.presence || I18n.default_locale) do
        ApplicationController.helpers.render_progress_control(
          ancestor, progress,
          has_children: Creatives::PermissionFilter.new(user: user).readable_ids(children).any?,
          can_write: ancestor.has_permission?(user, :write) && !origin.read_only_source?
        )
      end
      { id: ancestor.id, progress: progress, progress_text: ancestor.send(:format_progress_text, progress, user), progress_html: control }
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
