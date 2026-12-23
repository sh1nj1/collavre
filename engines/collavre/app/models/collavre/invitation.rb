module Collavre
  class Invitation < ApplicationRecord
    self.table_name = "invitations"

    belongs_to :inviter, class_name: Collavre.configuration.user_class_name
    belongs_to :creative, class_name: "Collavre::Creative"

    enum :permission, CreativeShare.permissions

    generates_token_for :invite, expires_in: 15.days

    validates :expires_at, presence: true

    before_validation :set_default_expires_at, on: :create

    # Grants the invited access. The owner needs none, and a share the user
    # already has (including a block) is kept.
    def accept_by!(user)
      update!(accepted_at: Time.current, email: user.email)
      return if creative.user == user

      share = CreativeShare.find_or_create_by!(creative: creative, user: user) do |new_share|
        new_share.permission = permission
        new_share.shared_by = inviter
      end
      return if share.no_access?

      Contact.ensure(user: inviter, contact_user: user)
      creative.create_linked_creative_for_user(user)
    end

    private

    def set_default_expires_at
      self.expires_at ||= 15.days.from_now
    end
  end
end
