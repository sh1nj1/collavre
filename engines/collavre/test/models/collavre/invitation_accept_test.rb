require "test_helper"

module Collavre
  class InvitationAcceptTest < ActiveSupport::TestCase
    setup do
      @owner = users(:one)
      @guest = users(:two)
      @creative = Creative.create!(user: @owner, description: "Invited")
      @invitation = Invitation.create!(inviter: @owner, creative: @creative, permission: :write)
    end

    test "grants access and links both people" do
      @invitation.accept_by!(@guest)

      assert @creative.has_permission?(@guest, :write)
      assert Contact.exists?(user: @owner, contact_user: @guest)
      assert_equal @guest.email, @invitation.reload.email
      assert @invitation.accepted_at
    end

    test "keeps the share the user already has" do
      CreativeShare.create!(creative: @creative, user: @guest, permission: :read)

      assert_no_difference("CreativeShare.count") { @invitation.accept_by!(@guest) }
      assert_equal "read", CreativeShare.find_by(creative: @creative, user: @guest).permission
    end

    test "a blocked user stays blocked and gets no link" do
      CreativeShare.create!(creative: @creative, user: @guest, permission: :no_access)

      assert_no_difference("Creative.count") { @invitation.accept_by!(@guest) }
      assert_not @creative.has_permission?(@guest, :read)
    end

    test "does not share the creative with its owner" do
      assert_no_difference("CreativeShare.count") { @invitation.accept_by!(@owner) }
    end
  end
end
