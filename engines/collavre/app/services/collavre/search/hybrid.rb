# frozen_string_literal: true

module Collavre
  module Search
    class Hybrid
      LIMIT = 50
      RRF_K = 60
      SEMANTIC_LIMIT = 20

      def self.enabled?
        SearchEntry.with_connection do |db|
          db.adapter_name == "PostgreSQL" && db.select_value("SELECT to_regclass('collavre_search.gemma') IS NOT NULL")
        end
      end

      def initialize(user:, scope:, query:, subtree: false)
        @subtree = subtree
        @user = user
        @scope = Creatives::PermissionResolver.new(user).visible(scope.where(origin_id: nil))
        @query = query.strip
      end

      def call
        return [] if @query.empty?

        keywords = keyword_ids
        semantic = semantic_ids
        ids = fuse(keywords, semantic)
        rows = @scope.where(id: ids).index_by(&:id)
        ids.filter_map { |id| rows[id] }
      end

      private

      def sources(local: false)
        comments = @user ? Comment.visible_to(@user) : Comment.public_only
        replies = @scope.joins(:comments).merge(comments)
        if local
          # Keep the body scan inside the subtree. OFFSET 0 prevents PostgreSQL
          # from flattening the lateral join and scanning every chunk first.
          [
            @scope.joins("JOIN LATERAL (SELECT body FROM search_entries WHERE creative_id = creatives.id AND source_updated_at = creatives.updated_at OFFSET 0) e ON true"),
            replies.joins("JOIN LATERAL (SELECT body FROM search_entries WHERE comment_id = comments.id AND source_updated_at = comments.updated_at OFFSET 0) e ON true")
          ]
        else
          [
            @scope.joins("JOIN search_entries e ON e.creative_id = creatives.id AND e.creative_id IS NOT NULL AND e.source_updated_at = creatives.updated_at"),
            replies.joins("JOIN search_entries e ON e.comment_id = comments.id AND e.comment_id IS NOT NULL AND e.source_updated_at = comments.updated_at")
          ]
        end
      end

      # Exclude old text while the indexing job is pending. Group by
      # source so different chunks can satisfy the query, but unrelated chats cannot.
      def keyword_ids
        titles, chats = sources(local: @subtree)
        @titles = matches(titles)
        replies = matches(chats.group("comments.id"))
        @titles | replies
      end

      def matches(rows)
        words = @query.split.uniq
        patterns = words.map { |word| "%#{SearchEntry.sanitize_sql_like(word.downcase)}%" }
        grouped = rows.where("LOWER(e.body) LIKE ANY (ARRAY[?])", patterns).group("creatives.id")
        if patterns.many?
          patterns.each { |pattern| grouped = grouped.having("BOOL_OR(LOWER(e.body) LIKE ?)", pattern) }
        end
        Creative.where(id: grouped.select("creatives.id")).order(Arel.sql("LENGTH(creatives.description)"), :id)
          .limit(LIMIT).pluck(:id)
      end

      def semantic_ids
        vector = EmbeddingGemma.query(@query)
        return [] unless vector

        distance = SearchEntry.sanitize_sql_array([ "MIN(g.embedding <=> ?::vector)", vector.to_json ])
        sources.flat_map do |rows|
          rows.joins("JOIN collavre_search.gemma g ON g.entry_id = e.id AND g.digest = e.digest")
            .group("creatives.id").having("#{distance} <= 0.6").order(Arel.sql(distance), "creatives.id")
            .limit(SEMANTIC_LIMIT).pluck("creatives.id", Arel.sql(distance))
        end.sort_by { |id, score| [ score, id ] }.map(&:first).uniq.first(SEMANTIC_LIMIT)
      end

      def fuse(keywords, semantic)
        scores = Hash.new(0.0)
        [ keywords, semantic ].each do |list|
          list.each_with_index { |id, rank| scores[id] += 1.0 / (RRF_K + rank + 1) }
        end
        ranked = scores.keys.sort_by { |id| [ -scores[id], id ] }
        ranked = [ @titles.first ] | ranked if @titles.any? && @query.split.size <= 3
        ranked.first(LIMIT)
      end
    end
  end
end
