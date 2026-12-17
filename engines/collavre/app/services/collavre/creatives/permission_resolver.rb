module Collavre
  module Creatives
    class PermissionResolver
      # One row per recipient and descendant, including explicit denials.
      def self.entries(ids, recipients: :all)
        shares = CreativeShare.joins("JOIN creative_hierarchies h ON h.ancestor_id = creative_shares.creative_id")
                              .where("h.descendant_id IN (?)", ids)
        shares = shares.where(user_id: recipients) unless recipients == :all
        ranked = shares.select(<<~SQL)
          h.descendant_id AS creative_id, creative_shares.user_id, creative_shares.permission,
          ROW_NUMBER() OVER (PARTITION BY h.descendant_id, creative_shares.user_id ORDER BY h.generations) AS distance_rank
        SQL
        CreativeShare.from(ranked, :creative_shares).where("distance_rank = 1")
      end

      def initialize(user)
        @user = user
        @uid = Integer(user.id) if user&.id
      end

      def visible(scope, minimum: :read, owned_shells: false)
        rank = CreativeShare.permissions.fetch(minimum.to_s)
        scoped(granted(scope, minimum: minimum).where(origin_sql(rank, owned_shells: owned_shells)))
      end

      # Rows whose own placement grants at least `minimum`, without the origin
      # check `visible` adds for linked shells.
      def granted(scope, minimum: :read, public_access: true)
        scope.where(at_least_sql(CreativeShare.permissions.fetch(minimum.to_s), public_access: public_access))
      end

      def scoped(scope)
        return scope unless Kollavy::AccessScope.restricted?(@user)

        scope.where(id: Kollavy::AccessScope.filter(scope.pluck(:id), @user))
      end

      def rank_for(id)
        Creative.connection.select_value("SELECT #{rank_sql} FROM creatives WHERE creatives.id = #{Integer(id)}")
      end

      # A named entry always wins, even when a public grant is closer.
      def rank_sql(row = "creatives", public_access: true)
        subject = @uid ? "s.user_id = #{@uid}" : "s.user_id IS NULL"
        subject += " OR s.user_id IS NULL" if @uid && public_access
        share = <<~SQL.squish
          (SELECT s.permission FROM creative_hierarchies h
           JOIN creative_shares s ON s.creative_id = h.ancestor_id
           WHERE h.descendant_id = #{row}.id AND (#{subject})
           ORDER BY CASE WHEN s.user_id IS NULL THEN 1 ELSE 0 END, h.generations LIMIT 1)
        SQL
        return share unless @uid

        "(CASE WHEN #{row}.user_id = #{@uid} THEN #{CreativeShare.permissions[:admin]} ELSE #{share} END)"
      end

      private

      # Every value spliced into this SQL is an integer this class coerced
      # (the user id, an enum rank) or a table alias written in this file.
      def at_least_sql(rank, public_access:)
        "#{rank_sql(public_access: public_access)} >= #{Integer(rank)}"
      end

      # A linked shell is readable only when its source is too; the owner's
      # own listing may still show shells whose source they lost.
      def origin_sql(rank, owned_shells:)
        origin = "creatives.origin_id IS NULL OR EXISTS (SELECT 1 FROM creatives source WHERE source.id = creatives.origin_id AND #{rank_sql('source')} >= #{Integer(rank)})"
        origin += " OR creatives.user_id = #{@uid}" if owned_shells && @uid
        origin
      end
    end
  end
end
