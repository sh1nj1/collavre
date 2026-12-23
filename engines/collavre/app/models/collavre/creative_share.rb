module Collavre
  class CreativeShare < ApplicationRecord
    self.table_name = "creative_shares"

    belongs_to :creative, class_name: "Collavre::Creative"
    belongs_to :user, class_name: Collavre.configuration.user_class_name, optional: true
    belongs_to :shared_by, class_name: Collavre.configuration.user_class_name, optional: true

    enum :permission, {
      no_access: 0,
      read: 1,
      feedback: 2,
      write: 3,
      admin: 4
    }

    validates :creative_id, presence: true

    validates :permission, presence: true
    validates :user_id, uniqueness: { scope: :creative_id }, allow_nil: true

    after_create_commit :notify_recipient, unless: :no_access?
    after_save :touch_share_roots
    after_destroy :touch_share_roots

    before_update :track_public_revocation, if: :permission_will_change_context?
    after_commit :expire_unpublished_assets
    after_rollback { @expire_public_assets = false }
    after_create :reconcile_topic_read_pointers_for_permission_change
    after_update :reconcile_topic_read_pointers_for_permission_change, if: :permission_context_changed?
    after_destroy :reconcile_topic_read_pointers_for_permission_change
    after_commit :broadcast_share_change, on: [ :create, :update ]
    after_commit :assign_public_id, on: [ :create, :update ], if: :public_grant?
    after_commit :resolve_permission_attentions
    after_destroy_commit :broadcast_share_destroy

    # Given ancestor_ids and ancestor_shares, returns the closest CreativeShare
    # in the ancestors. If there is no ancestor share, returns nil.
    def self.closest_parent_share(ancestor_ids, ancestor_shares)
      ancestor_shares.to_a.min_by { |s| ancestor_ids.index(s.creative_id) || Float::INFINITY }
    end

    def sharer_id
      shared_by_id || creative.user_id
    end

    # A public grant (no user) that allows reading publishes the creative.
    def public_grant?
      user_id.nil? && !no_access?
    end

    private

    def permission_will_change_context?
      will_save_change_to_permission? || will_save_change_to_user_id? || will_save_change_to_creative_id?
    end

    def track_public_revocation
      @expire_public_assets ||= user_id_in_database.nil? && permission_in_database != "no_access" &&
        (will_save_change_to_user_id? || will_save_change_to_creative_id? || no_access?)
    end

    def expire_unpublished_assets
      return unless @expire_public_assets || (user_id.nil? && (destroyed? || no_access?))

      @expire_public_assets = false
      CdnInvalidation.invalidate_all_public_assets
    end

    # Give a newly published creative its public address up front, so the
    # sitemap and share modal rarely need to assign one on a read.
    def assign_public_id
      creative&.effective_origin&.ensure_public_id!
    end

    def touch_share_roots
      creatives_to_touch = []

      # Current creative
      creatives_to_touch << creative if creative

      # Old creative if changed (check before_last_save because we are in after_save)
      if saved_change_to_creative_id?
        old_id = creative_id_before_last_save
        if old_id && old_id != creative_id
          creatives_to_touch << Creative.find_by(id: old_id)
        end
      end

      creatives_to_touch.compact.uniq.each do |c|
        c.touch
      end
    end

    # Any change to a share can give a requester what they asked for: a grant,
    # but also a removed override or denial that uncovers an inherited one.
    def resolve_permission_attentions
      InboxAttention.resolve_for_share(self)
    rescue StandardError => e
      Rails.logger.error("[InboxAttention] auto-resolve failed for share #{id}: #{e.class} #{e.message}")
    end

    def notify_recipient
      return unless Current.user && user
      return if user.ai_user?
      inbox_creative = Creative.inbox_for(user)
      short_title = Collavre::HtmlText.markdown_label(creative.effective_description, 30)
      creative_path = Collavre::Engine.routes.url_helpers.creative_path(creative, open_comments: true)
      creative_link = "[#{short_title}](#{creative_path})"
      msg = I18n.t(
        "collavre.inbox.creative_shared",
        user: Current.user.display_name,
        short_title: creative_link,
        locale: user.locale || "en"
      )
      system_topic = inbox_creative.system_topic(fallback_user: user)
      Comment.create!(
        creative: inbox_creative,
        topic: system_topic,
        content: msg,
        user: nil,
        skip_default_user: true
      )
    end

    def broadcast_share_change
      previous_permission = saved_change_to_permission? ? permission_before_last_save : nil

      CommentsPresenceChannel.broadcast_shares_changed(
        creative.effective_origin.id,
        shared_user_id: user_id,
        permission: permission,
        action: previously_new_record? ? "created" : "updated",
        has_access: permission_allows_access?(permission),
        can_comment: permission_allows_comment?(permission),
        has_access_changed: permission_allows_access?(previous_permission) != permission_allows_access?(permission),
        can_comment_changed: permission_allows_comment?(previous_permission) != permission_allows_comment?(permission)
      )
    end

    def broadcast_share_destroy
      previous_permission = permission

      CommentsPresenceChannel.broadcast_shares_changed(
        creative.effective_origin.id,
        shared_user_id: user_id,
        permission: nil,
        action: "destroyed",
        has_access: false,
        can_comment: false,
        has_access_changed: permission_allows_access?(previous_permission),
        can_comment_changed: permission_allows_comment?(previous_permission)
      )
    end

    # Older topic moves could leave a reader's pointer at the former source.
    # Reconcile those historical rows after a share mutation: a direct,
    # inherited, or public grant restores the pointer to its topic's Creative.
    # Pointers remain durable across revocations; read-receipt rendering filters
    # them by current access, so a later grant can restore the exact cursor.
    def reconcile_topic_read_pointers_for_permission_change
      self.class.reconcile_topic_read_pointers(
        reconciliation_creative_ids,
        user_ids: reconciliation_user_ids
      )
    end

    # Reattaches a durable per-topic cursor to its topic's current Creative
    # whenever a permission change gives a reader access to that destination.
    # It intentionally leaves revoked readers' cursors in place: receipt
    # rendering filters access, and a later grant can then restore the cursor.
    def self.reconcile_topic_read_pointers(destination_ids, user_ids: nil)
      access_by_destination_and_user = {}

      pointers = CommentReadPointer.joins(:topic).where(topics: { creative_id: destination_ids })
      pointers = pointers.where("comment_read_pointers.creative_id <> topics.creative_id OR comment_read_pointers.creative_id IS NULL")
      pointers = pointers.where(user_id: user_ids) if user_ids

      pointers
        .includes(:user, topic: :creative)
        .find_each do |pointer|
          destination = pointer.topic.creative
          access_key = [ destination.id, pointer.user_id ]
          has_access = access_by_destination_and_user.fetch(access_key) do
            access_by_destination_and_user[access_key] = read_access_from_shares?(destination, pointer.user)
          end

          if has_access
            Topics::ReadPointerRelocator.relocate(pointer, destination) unless pointer.creative_id == destination.id
          end
        end
    end

    # A relocated share changes access in both its new subtree and the subtree it
    # vacated. Keep both in the reconciliation set so the permission transition
    # is evaluated symmetrically.
    def reconciliation_creative_ids
      roots = [ creative.effective_origin.id ]
      if saved_change_to_creative_id? && creative_id_before_last_save
        roots << Creative.find_by(id: creative_id_before_last_save)&.effective_origin&.id
      end

      CreativeHierarchy.where(ancestor_id: roots.compact).select(:descendant_id)
    end

    # A named share can change access only for its prior or current recipient.
    # A transition to or from public affects every reader, so it deliberately
    # keeps the full scan even when the other side is a named recipient.
    def reconciliation_user_ids
      return user_id ? [ user_id ] : nil if previously_new_record? || destroyed?
      return nil if user_id.nil? || user_id_before_last_save.nil?

      [ user_id, user_id_before_last_save ].compact.uniq
    end

    def self.read_access_from_shares?(destination, reader)
      return false unless reader

      readable_user_ids_from_shares(destination, [ reader.id ]).include?(reader.id)
    end

    # Resolves access for a group of readers from one snapshot of the creative's
    # share hierarchy. Receipt rendering commonly has one pointer per topic, so
    # checking every pointer independently would repeat the same ancestor and
    # share queries for each topic.
    def self.readable_user_ids_from_shares(destination, user_ids)
      user_ids = user_ids.compact.uniq
      return [] if user_ids.empty?

      readable_user_ids = user_ids & [ destination.user_id ]

      ancestor_ids = [ destination.id ] + destination.ancestors.pluck(:id)
      shares_by_user_id = CreativeShare
        .where(creative_id: ancestor_ids, user_id: user_ids + [ nil ])
        .to_a
        .group_by(&:user_id)
      public_share = CreativeShare.closest_parent_share(ancestor_ids, shares_by_user_id[nil])

      user_ids.each do |user_id|
        next if readable_user_ids.include?(user_id)

        personal_share = CreativeShare.closest_parent_share(ancestor_ids, shares_by_user_id[user_id])
        effective_share = personal_share || public_share
        readable_user_ids << user_id if effective_share &&
          CreativeShare.permissions.fetch(effective_share.permission) >= CreativeShare.permissions.fetch("read")
      end

      readable_user_ids
    end

    def permission_context_changed?
      saved_change_to_permission? || saved_change_to_user_id? || saved_change_to_creative_id?
    end

    def permission_allows_access?(value)
      value.present? && value != "no_access"
    end

    def permission_allows_comment?(value)
      value.present? && CreativeShare.permissions[value] >= CreativeShare.permissions["feedback"]
    end
  end
end
