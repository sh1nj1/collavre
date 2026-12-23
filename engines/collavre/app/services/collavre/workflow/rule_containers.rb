# frozen_string_literal: true

module Collavre
  module Workflow
    # Documents whose active subtree holds nothing but workflow rules or
    # reusable prompts. Such a document only exists to hold them, so it is
    # configuration, not content.
    module RuleContainers
      KINDS = [ Resolver::RULE_KIND, "prompt" ].freeze
      DESCENDANTS = <<~SQL.squish
        SELECT 1 FROM creative_hierarchies
        INNER JOIN creatives descendants ON descendants.id = creative_hierarchies.descendant_id
        WHERE creative_hierarchies.ancestor_id = creatives.id
          AND creative_hierarchies.generations > 0
          AND descendants.archived_at IS NULL
      SQL

      # The subset of +ids+ that are such containers, in one query.
      def self.ids(ids)
        ids = ids.compact.uniq
        return Set.new if ids.empty?

        Creative.where(id: ids)
          .where("COALESCE(creatives.data ->> 'kind', '') NOT IN (?)", KINDS)
          .where("EXISTS (#{DESCENDANTS})")
          .where("NOT EXISTS (#{DESCENDANTS} AND COALESCE(descendants.data ->> 'kind', '') NOT IN (?))", KINDS)
          .pluck(:id).to_set
      end
    end
  end
end
