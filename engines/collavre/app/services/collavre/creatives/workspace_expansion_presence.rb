module Collavre
  module Creatives
    # Unsaved children establish expandability without consuming the saved-ID
    # traversal budget. Reserve one probe per candidate so earlier hidden branches
    # cannot starve later candidates; deeper scans share one restoration budget.
    # At most limit candidates and 2 * limit child rows are inspected per render.
    class WorkspaceExpansionPresence
      def initialize(user:, limit:)
        @filter = PermissionFilter.new(user: user)
        @limit = limit
        @probes_remaining = limit
        @remaining = limit
      end

      # Fetch one ordered child per origin, then check all permissions together.
      # A first child on the current path requires the original path-specific scan.
      def preload(creatives)
        origins = creatives.map { |creative| creative.effective_origin.id }.uniq
        return if origins.empty?

        first_child = Creative.active.where("creatives.parent_id = parents.id")
          .reorder(:sequence, :id).limit(1).select(:id)
        @first_ids = Creative.from("creatives parents").where("parents.id IN (?)", origins)
          .pluck("parents.id", Arel.sql("(#{first_child.to_sql})")).to_h
        @readable = @filter.readable_ids(@first_ids.values.compact).to_set
      end

      def visible_child?(creative, excluding:)
        return false unless @probes_remaining.positive?

        @probes_remaining -= 1
        origin_id = creative.effective_origin.id
        offset = 0
        if @first_ids&.key?(origin_id)
          first = @first_ids.fetch(origin_id)
          return false unless first
          return true if !excluding.include?(first) && @readable.include?(first)

          offset = 1 unless excluding.include?(first)
        end
        scan_children(origin_id, excluding, offset)
      end

      private

      def scan_children(origin_id, excluding, offset)
        candidates = Creative.active.where(parent_id: origin_id).where.not(id: excluding.to_a)
        remaining = @limit - offset
        while remaining.positive?
          batch_size = offset.zero? ? 1 : [ 100, @remaining ].min
          break if batch_size.zero?
          ids = candidates.reorder(:sequence, :id).offset(offset).limit([ remaining, batch_size ].min).pluck(:id)
          return false if ids.empty?

          @remaining -= ids.size unless offset.zero?
          remaining -= ids.size
          return true if @filter.readable_ids(ids).any?

          offset += ids.size
        end
        false
      end
    end
  end
end
