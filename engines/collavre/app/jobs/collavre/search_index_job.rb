# frozen_string_literal: true

module Collavre
  # Refreshes the search entries of one changed source. A topic has no entries
  # of its own; its name is context for its comments.
  class SearchIndexJob < ApplicationJob
    queue_as :default

    def perform(kind, id)
      case kind
      when "creative"
        retitled = Search::SourceIndexer.creative(id)
        Search::StaleContext.creative(id) if retitled
      when "comment" then Search::SourceIndexer.comment(id)
      when "topic" then Search::StaleContext.topic(id)
      else raise ArgumentError, "unknown search source: #{kind}"
      end
    end
  end
end
