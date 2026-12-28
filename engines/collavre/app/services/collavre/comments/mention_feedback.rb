module Collavre
  module Comments
    class MentionFeedback
      def initialize(comment, enabled: true)
        @creative = comment.creative
        @sender = comment.user
        @users = enabled ? candidates(comment) : []
      end

      def confirmation(confirmed)
        return if users.empty? || ids == confirmed

        { feedback_ids: ids, message: I18n.t("collavre.comments.confirm_feedback", names: users.map(&:name).join(", ")) }
      end

      def save
        return yield if users.empty?

        CreativeShare.transaction do
          users.each { |user| grant(user) }
          raise ActiveRecord::Rollback unless yield
          true
        end
      end

      private

      attr_reader :creative, :sender, :users

      def ids
        users.map(&:id).join(",")
      end

      def candidates(comment)
        return [] if comment.private?
        return [] unless comment.content.to_s.include?("@") && creative.has_permission?(sender, :admin)

        text = MentionParser.routing_text(comment.content)
        identified_users(comment, text).reject { |user| creative.has_permission?(user, :feedback) }
      end

      # Names are not unique. Notifying every namesake is harmless, but granting
      # access is not, so a shared name counts only when an email settles it.
      def identified_users(comment, text)
        emails = comment.mentioned_emails(text)
        mentioned = comment.mentioned_users(text).order(:id).to_a
        namesakes = mentioned.group_by { |user| user.name.downcase }
        mentioned.select { |user| emails.include?(user.email) || namesakes[user.name.downcase].one? }
      end

      def grant(user)
        ancestors = creative.ancestors.pluck(:id)
        shares = CreativeShare.where(creative_id: ancestors, user: user, permission: [ :no_access, :feedback, :write, :admin ])
        if CreativeShare.closest_parent_share(ancestors, shares)&.no_access?
          raise Blocked
        end

        share = CreativeShare.lock.find_or_initialize_by(creative: creative, user: user)
        return if share.persisted? && !share.read? && !share.no_access?

        share.shared_by ||= sender
        share.update!(permission: :feedback)
        creative.create_linked_creative_for_user(user)
        Contact.ensure(user: sender, contact_user: user)
        Contact.ensure(user: creative.user, contact_user: user)
      end

      class Blocked < StandardError; end
    end
  end
end
