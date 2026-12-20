module Collavre
  module Creatives
    class ChildPage
      PAGE_SIZE = 50
      INITIAL_ROW_TARGET = 40

      # Only the first direct page has a paint budget. Estimate its size from
      # visible child IDs before loading records. Keep branches intact, even
      # when a single branch (including deeper levels) exceeds the target.
      def self.limit_expanded(rows, children_index, pagination, &expanded)
        branches = rows.select(&expanded)
        return rows if branches.empty?

        ActiveRecord::Associations::Preloader.new(records: branches, associations: :origin).call
        children_index.index(branches)
        count = 0
        rows.each_with_index do |row, i|
          count += 1 + children_index.child_ids(row).size
          next if count < INITIAL_ROW_TARGET
          break if i == rows.size - 1

          pagination.merge!(has_more: true, next_cursor: cursor_for(row))
          return rows.take(i + 1)
        end
        rows
      end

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
