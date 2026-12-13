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
      CANDIDATE_IDS_SQL = "creatives.id IN (" \
                          "SELECT creatives.id FROM creatives WHERE LOWER(creatives.description) LIKE :q ESCAPE '\\' " \
                          "UNION " \
                          "SELECT comments.creative_id FROM comments WHERE LOWER(comments.content) LIKE :q ESCAPE '\\')"
      WORD_MATCH_SQL = "(LOWER(creatives.description) LIKE :q ESCAPE '\\' " \
                       "OR LOWER(comments.content) LIKE :q ESCAPE '\\')"

      # Keep matches as a relation so callers can order and window them in SQL.
      def matched_relation
        words = params[:search].to_s.strip.split(/\s+/).first(MAX_SEARCH_WORDS)
        return nil if words.empty?

        candidates = scope.where(CANDIDATE_IDS_SQL, q: like_pattern(words.max_by(&:length)))
        return candidates if words.one?

        verify_matches(candidates, words)
      end

      private

      # Every word must match the description or the same joined comment.
      def verify_matches(candidates, words)
        joined = candidates.left_joins(:comments).distinct
        words.reduce(joined) { |relation, word| relation.where(WORD_MATCH_SQL, q: like_pattern(word)) }
      end

      def like_pattern(word)
        "%#{ActiveRecord::Base.sanitize_sql_like(word.downcase)}%"
      end
    end
  end
end
end
