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

      # Keep matches as a relation so callers can order and window them in SQL.
      def matched_relation
        words = params[:search].to_s.strip.split(/\s+/).first(MAX_SEARCH_WORDS)
        return nil if words.empty?

        anchor = words.max_by(&:length)
        candidates = scope.where("creatives.id IN (#{candidate_ids_sql(like_pattern(anchor))})")
        return candidates if words.one?

        verify_matches(candidates, words)
      end

      private

      def candidate_ids_sql(pattern)
        description_ids = Creative.select(:id).where("LOWER(creatives.description) LIKE ? ESCAPE '\\'", pattern)
        comment_ids = Comment.select(:creative_id).where("LOWER(comments.content) LIKE ? ESCAPE '\\'", pattern)

        "#{description_ids.to_sql} UNION #{comment_ids.to_sql}"
      end

      # Every word must match the description or the same joined comment.
      def verify_matches(candidates, words)
        conditions = []
        binds = {}

        words.each_with_index do |word, i|
          key = :"q#{i}"
          binds[key] = like_pattern(word)
          conditions << "(LOWER(creatives.description) LIKE :#{key} ESCAPE '\\' " \
                        "OR LOWER(comments.content) LIKE :#{key} ESCAPE '\\')"
        end

        candidates.left_joins(:comments).where(conditions.join(" AND "), **binds).distinct
      end

      def like_pattern(word)
        "%#{ActiveRecord::Base.sanitize_sql_like(word.downcase)}%"
      end
    end
  end
end
end
