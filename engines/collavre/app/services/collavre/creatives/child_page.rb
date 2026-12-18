module Collavre
  module Creatives
    class ChildPage
      PAGE_SIZE = 50

      def self.call(scope, cursor:)
        if cursor.present?
          cursor = /\A(-?\d{1,19}),([0-9]{1,19})\z/.match(cursor.to_s)
          raise ActionController::BadRequest unless cursor

          scope = scope.where("(creatives.sequence, creatives.id) > (?, ?)", cursor[1].to_i, cursor[2].to_i)
        end

        rows = scope.limit(PAGE_SIZE + 1).to_a
        return [ rows, nil ] if rows.size <= PAGE_SIZE

        rows.pop
        [ rows, "#{rows.last.sequence},#{rows.last.id}" ]
      end
    end
  end
end
