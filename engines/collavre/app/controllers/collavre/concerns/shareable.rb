module Collavre
  module Concerns
    module Shareable
      extend ActiveSupport::Concern

      def request_permission
        creative = @creative.effective_origin
        if creative.user == Current.user || creative.has_permission?(Current.user, :write)
          return head :unprocessable_entity
        end

        # A requester who already has some access (read or feedback) is
        # specifically asking for a write upgrade — distinguish that from a
        # from-zero access request so the owner knows which one it is.
        already_has_read_access = creative.has_permission?(Current.user, :read)

        short_title = Collavre::HtmlText.markdown_label(creative.effective_origin.description, 10)
        creative_path = Collavre::Engine.routes.url_helpers.creative_path(creative, open_comments: true)
        creative_link = "[#{short_title}](#{creative_path})"

        notify_permission_request(creative, creative_link, already_has_read_access)

        head :ok
      end

      private

      # The owner is asked to act, so the notice is tracked as a pending
      # attention until access is granted.
      def notify_permission_request(creative, creative_link, upgrade)
        owner = creative.user
        inbox_creative = Creative.inbox_for(owner)
        msg = I18n.t(
          upgrade ? "collavre.inbox.write_permission_requested" : "collavre.inbox.permission_requested",
          user: Current.user.display_name,
          short_title: creative_link,
          locale: owner.locale || "en"
        )
        notice = Comment.create!(
          creative: inbox_creative,
          topic: inbox_creative.system_topic(fallback_user: owner),
          content: msg,
          user: nil,
          skip_default_user: true
        )
        InboxAttention.track!(inbox_comment: notice, recipient: owner, kind: "review",
          source_creative: creative, actor: Current.user, requested_permission: upgrade ? "write" : "read")
      end
    end
  end
end
