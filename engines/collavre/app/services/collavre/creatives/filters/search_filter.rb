module Collavre
module Creatives
  module Filters
    class SearchFilter < BaseFilter
      MAX_SEARCH_WORDS = 5

      def active?
        params[:search].present?
      end

      def match
        matched_relation&.pluck(:id) || []
      end

      # Constant SQL with bind parameters only: no interpolation of user input.
      # Mirrors Comment.visible_to, so a match never reveals a private comment.
      # A signed-out viewer binds NULL, which matches public comments only.
      VISIBLE_COMMENT_SQL = "comments.creative_id IN (:chat_ids) AND comments.deleting_at IS NULL AND (comments.private = :public " \
                            "OR comments.user_id = :viewer OR comments.approver_id = :viewer)"
      CANDIDATE_IDS_SQL = "creatives.id IN (" \
                          "SELECT creatives.id FROM creatives WHERE LOWER(creatives.description) LIKE :q ESCAPE '\\' " \
                          "UNION " \
                          "SELECT comments.creative_id FROM comments WHERE LOWER(comments.content) LIKE :q ESCAPE '\\' " \
                          "AND #{VISIBLE_COMMENT_SQL})"
      WORD_MATCH_SQL = "(LOWER(creatives.description) LIKE :q ESCAPE '\\' " \
                       "OR (LOWER(comments.content) LIKE :q ESCAPE '\\' AND #{VISIBLE_COMMENT_SQL}))"

      # Keep matches as a relation so callers can order and window them in SQL.
      def matched_relation
        words = params[:search].to_s.strip.split(/\s+/).first(MAX_SEARCH_WORDS)
        return nil if words.empty?

        candidates = scope.where(CANDIDATE_IDS_SQL, binds(words.max_by(&:length)))
        return candidates if words.one?

        verify_matches(candidates, words)
      end

      private

      # Every word must match the description or the same joined comment.
      def verify_matches(candidates, words)
        joined = candidates.left_joins(:comments).distinct
        words.reduce(joined) { |relation, word| relation.where(WORD_MATCH_SQL, binds(word)) }
      end

      def binds(word)
        chat_ids = PermissionResolver.new(user).visible(Creative.all, minimum: :feedback).select(:id)
        { q: like_pattern(word), chat_ids: chat_ids, public: false, viewer: user&.id }
      end

      def like_pattern(word)
        "%#{ActiveRecord::Base.sanitize_sql_like(word.downcase)}%"
      end
    end
  end
end
end
