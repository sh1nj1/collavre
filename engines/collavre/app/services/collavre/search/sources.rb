# frozen_string_literal: true

module Collavre
  module Search
    # The rows worth searching. Indexing a source and finding stale ones both
    # start here: a rule in only one of them would leave rows that count as
    # missing forever.
    module Sources
      module_function

      # A linked shell has no text of its own.
      def creatives = Creative.where(origin_id: nil)

      # Automatic comments (inbox notices, engine events, waiting notices) have no
      # author and repeat what is written elsewhere, so an engine keeps a comment
      # out of search by creating it without one. A merged or compressed summary
      # also loses its author when the account is deleted, but is still content.
      # A streaming reply is indexed when its final text is saved.
      def comments
        summaries = CommentSnapshot.where.not(result_comment_id: nil).select(:result_comment_id)
        Comment.where.not(user_id: nil).or(Comment.where(id: summaries))
               .where.not(content: Comment::STREAMING_PLACEHOLDER_CONTENT)
               .where("LTRIM(comments.content, ?) NOT LIKE ?", " \r\n\t", "#{ProviderFailure::BANNER}%")
      end
    end
  end
end
