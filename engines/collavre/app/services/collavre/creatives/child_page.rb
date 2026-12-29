module Collavre
  module Creatives
    class ChildPage
      PAGE_SIZE = 50
      INITIAL_ROW_TARGET = 40

      # Amortize the full filter pass when scrolling through large results.
      CONTINUATION_ROW_TARGET = 200

      attr_reader :branch_filters, :remaining

      # Filtered paths can cross a page boundary at any depth, even on a
      # continuation. Browse trees only bound the first expanded page.
      def self.for_tree(pagination, rows, children_index, params, filtered:, first_page:, &expanded)
        return unless pagination&.key?(:next_cursor)

        if filtered
          filters = params.slice(*FilterState::FILTER_KEYS.map(&:to_s), "search_mode")
        elsif !first_page || params["cursor"].present? || rows.none?(&expanded)
          return
        end
        continuing = filtered && (params["cursor"].present? || params.key?("tree_root_id"))
        new(pagination, rows.size, children_index, filters, continuing)
      end

      # Bound materialization before the batched level reads. Deeper branches
      # can still displace siblings during the final depth-first walk.
      def limit_expanded(rows, &expanded)
        branches = rows.select(&expanded)
        ActiveRecord::Associations::Preloader.new(records: branches, associations: :origin).call
        @children_index.index(branches)
        count = 0
        rows.each_with_index do |row, i|
          count += 1 + @children_index.child_ids(row).size
          return rows.take(i + 1) if count >= remaining
        end
        rows
      end

      def initialize(pagination, root_count, children_index, filters, continuing)
        @branch_filters = filters
        @children_index = children_index
        @pagination = pagination
        @root_count = root_count
        @remaining = continuing ? CONTINUATION_ROW_TARGET : INITIAL_ROW_TARGET
      end

      # Unwind in reading order: the innermost unfinished list resumes
      # first, followed by its ancestors and finally the direct page.
      def render(rows, parent)
        nodes = []
        rows.each do |row|
          break if @remaining.zero?

          @remaining -= 1
          nodes.concat(yield(row))
        end
        total = parent ? @children_index.child_ids(parent).size : @root_count
        resume_after(parent, nodes.empty? ? nil : rows[nodes.size - 1]) if nodes.size < total
        nodes
      end

      # A parent can itself occupy the last slot. Its first child page
      # then starts without a cursor, just like a manual expansion.
      def resume_after(parent, last)
        @pagination[:has_more] = true
        cursor = self.class.cursor_for(last) if last
        if parent
          (@pagination[:branches] ||= []) << { id: parent.id, next_cursor: cursor }
        else
          @pagination[:next_cursor] = cursor
        end
      end
      private :resume_after

      def self.cursor_for(row)
        "#{row.sequence},#{row.id}"
      end

      def self.call(scope, cursor:)
        if cursor.present?
          cursor = /\A(-?\d{1,19}),([0-9]{1,19})\z/.match(cursor.to_s)
          raise ActionController::BadRequest unless cursor

          scope = scope.where("(creatives.sequence, creatives.id) > (?, ?)", cursor[1].to_i, cursor[2].to_i)
        end

        rows = scope.limit(PAGE_SIZE + 1).to_a
        return [ rows, nil ] if rows.size <= PAGE_SIZE

        rows.pop
        [ rows, cursor_for(rows.last) ]
      end
    end
  end
end
