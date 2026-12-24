# frozen_string_literal: true

module Collavre
  module Topics
    # Topic names are unique per creative. Sub-topics are named after a message
    # rather than by the user, so a clash gets a counter instead of an error.
    module UniqueName
      module_function

      def for(creative, base, also_taken: [])
        taken = creative.topics.where("name LIKE ?", "#{Topic.sanitize_sql_like(base)}%").pluck(:name) + also_taken
        return base unless taken.include?(base) || ReservedName.reserved?(creative, base)

        counter = 2
        counter += 1 while taken.include?("#{base} #{counter}")
        "#{base} #{counter}"
      end
    end
  end
end
