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

      # `filter` takes matched ids and returns the ones to keep. It runs before
      # the limits, so a match ranked below them is not lost. It stays out of the
      # SQL because joining it there led PostgreSQL to plans that took over 30s.
      def initialize(user:, scope:, query:, subtree: false, filter: nil)
        @filter = filter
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

      # Stale entries still count. Shares, progress and ancestor renames touch a
      # row or its context without changing its text, and hiding it until the
      # next sweep would lose results. Access is checked on the live row.
      def sources(local: false)
        comments = @user ? Comment.visible_to(@user) : Comment.public_only
        replies = @scope.joins(:comments).merge(comments)
        if local
          # Keep the body scan inside the subtree. OFFSET 0 prevents PostgreSQL
          # from flattening the lateral join and scanning every chunk first.
          [
            @scope.joins("JOIN LATERAL (SELECT body FROM search_entries WHERE creative_id = creatives.id OFFSET 0) e ON true"),
            replies.joins("JOIN LATERAL (SELECT body FROM search_entries WHERE comment_id = comments.id OFFSET 0) e ON true")
          ]
        else
          [
            @scope.joins("JOIN search_entries e ON e.creative_id = creatives.id AND e.creative_id IS NOT NULL"),
            replies.joins("JOIN search_entries e ON e.comment_id = comments.id AND e.comment_id IS NOT NULL")
          ]
        end
      end

      # Group by source so different chunks can satisfy the query, but
      # unrelated chats cannot.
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
        ids = Creative.where(id: grouped.select("creatives.id")).order(Arel.sql("LENGTH(creatives.description)"), :id)
          .limit(sql_limit(LIMIT)).pluck(:id)
        keep(ids).first(LIMIT)
      end

      def semantic_ids
        vector = EmbeddingGemma.query(@query)
        return [] unless vector

        distance = SearchEntry.sanitize_sql_array([ "MIN(g.embedding <=> ?::halfvec(768))", vector.to_json ])
        ranked = sources.flat_map do |rows|
          rows.joins("JOIN collavre_search.gemma g ON g.entry_id = e.id AND g.digest = e.digest")
            .group("creatives.id").having("#{distance} <= 0.6").order(Arel.sql(distance), "creatives.id")
            .limit(sql_limit(SEMANTIC_LIMIT)).pluck("creatives.id", Arel.sql(distance))
        end.sort_by { |id, score| [ score, id ] }.map(&:first).uniq
        keep(ranked).first(SEMANTIC_LIMIT)
      end

      def sql_limit(limit) = @filter ? nil : limit

      def keep(ids) = @filter ? ids & @filter.call(ids) : ids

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
