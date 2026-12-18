module Collavre
  module Creatives
    # Reserve a first saved child for each origin; share extra rows fairly within
    # each level. Unreadable siblings cannot consume another origin's first probe.
    # Both counters span the entire restoration: at most 2 * limit rows are read.
    class WorkspaceExpansionCandidates
      def initialize(limit:)
        @limit = limit
        @parents_remaining = limit
        @extra_remaining = limit
      end

      def rows(candidates, origin_ids, saved_count)
        parents = origin_ids.first(@parents_remaining)
        @parents_remaining -= parents.size
        # For small preferences the entire saved set fits in the inspection
        # budget. Cache its edges once across levels, retaining the same quotas.
        if saved_count && saved_count <= @limit
          @grouped ||= candidates.unscope(where: :parent_id).pluck(:id, :parent_id).group_by(&:last)
        end
        parents.each_with_index.flat_map do |origin_id, position|
          quota = 1 + @extra_remaining / (parents.size - position)
          rows = if @grouped
            @grouped.fetch(origin_id, []).first(quota)
          else
            candidates.where(parent_id: origin_id).limit(quota).pluck(:id, :parent_id)
          end
          @extra_remaining -= [ rows.size - 1, 0 ].max
          rows
        end
      end
    end
  end
end
