module Collavre
  module Inbox
    class BadgeComponent < ViewComponent::Base
      attr_reader :badge_id, :show_zero

      def initialize(user: nil, creative: nil, count: nil, badge_id: "desktop-inbox-badge", show_zero: false)
        @user = user
        @creative = creative
        @count = count
        @badge_id = badge_id
        @show_zero = show_zero
      end

      def count
        return @count if @count

        return 0 unless @creative && @user

        unread_count_for_creative
      end

      private

      def unread_count_for_creative
        Comments::InboxNoticesPage.new(@creative, @user).unread_count
      end
    end
  end
end
