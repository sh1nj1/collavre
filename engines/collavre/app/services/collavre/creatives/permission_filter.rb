module Collavre
  module Creatives
    class PermissionFilter
      def initialize(user:)
        @resolver = PermissionResolver.new(user)
      end

      def readable_ids(ids, min_permission: :read)
        ids = normalize(ids)
        visible = @resolver.visible(Creative.where(id: ids), minimum: min_permission).pluck(:id).to_set
        ids.select { |id| visible.include?(id) }
      end

      def all_readable?(ids, min_permission: :read)
        ids = ids.to_a.uniq
        Creative.uncached { readable_ids(ids, min_permission: min_permission).size == ids.size }
      end

      def ranks_for(ids)
        mapping = EffectiveCreativeResolution.effective_creative_ids(normalize(ids))
        ranks = Creative.where(id: mapping.values.uniq).pluck(:id, Arel.sql(@resolver.rank_sql)).to_h
        mapping.transform_values { |id| ranks[id] }.compact
      end

      private

      def normalize(ids)
        ids.to_a.filter_map { |id| Integer(id, exception: false) }.uniq
      end
    end
  end
end
