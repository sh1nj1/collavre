module Collavre
  class Creative < ApplicationRecord
    module Permissible
      extend ActiveSupport::Concern

      included do
        has_many :creative_shares, class_name: "Collavre::CreativeShare", dependent: :destroy
        after_update :reconcile_topic_read_pointers_for_owner_change, if: :saved_change_to_user_id?
        before_update :track_public_move, if: -> { will_save_change_to_parent_id? || will_save_change_to_origin_id? }
        after_commit :expire_moved_assets
        after_rollback { @expire_moved_assets = false }
      end

      def has_permission?(user, required_permission = :read)
        Collavre::Creatives::PermissionChecker.new(self, user).allowed?(required_permission)
      end

      # Returns only children for which the user has at least the given permission
      def children_with_permission(user = nil, min_permission = :read)
        visible_children(user || Collavre.current_user, min_permission).to_a
      end

      def visible_children(user, minimum = :read)
        scope = Creative.where(parent_id: effective_origin(Set.new).id)
        Creatives::PermissionResolver.new(user).visible(scope, minimum: minimum, owned_shells: true).order(:sequence, :id)
      end

      def all_shared_users(required_permission = :no_access)
        base_creative = effective_origin(Set.new)
        ancestor_ids = [ base_creative.id ] + base_creative.ancestors.pluck(:id)
        required_permission_level = CreativeShare.permissions.fetch(required_permission.to_s)

        shares = CreativeShare.where(creative_id: ancestor_ids).includes(:user)
        shares_for_user_hash = shares.group_by(&:user_id)

        shares_for_user_hash.filter_map do |_user_id, user_shares|
          closest_share = CreativeShare.closest_parent_share(ancestor_ids, user_shares)
          next unless closest_share

          closest_permission_level = CreativeShare.permissions.fetch(closest_share.permission.to_s)
          next if closest_permission_level < required_permission_level

          closest_share
        end
      end

      def find_ai_agent(required_permission = :write, capability: nil, excluding: nil)
        base_creative = effective_origin(Set.new)
        ancestor_ids = [ base_creative.id ] + base_creative.ancestors.pluck(:id)
        all_shared_users(required_permission)
          .select { |share| share.user&.ai_user? && share.user_id != excluding && (!capability || share.user.supports?(capability)) }
          .min_by { |share| [ ancestor_ids.index(share.creative_id), share.id ] }&.user
      end

      private

      def track_public_move
        @expire_moved_assets ||= Creatives::PermissionChecker.current_allowed?(id, nil)
      end

      def expire_moved_assets
        return unless @expire_moved_assets

        @expire_moved_assets = false
        CdnInvalidation.invalidate_all_public_assets
      end

      # Topic moves preserve a reader's cursor on the source until that reader
      # gains access to the destination. A Creative ownership transfer is one
      # such grant, but it does not touch CreativeShare, so reconcile the new
      # owner's durable pointers here as well.
      def reconcile_topic_read_pointers_for_owner_change
        return unless user_id

        CreativeShare.reconcile_topic_read_pointers(effective_origin.id, user_ids: [ user_id ])
      end
    end
  end
end
