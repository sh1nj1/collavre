# frozen_string_literal: true

module Collavre
  module Search
    # The optional engine that ranks search text by meaning. It registers itself
    # in a to_prepare block; without one, search matches keywords only.
    #
    # A provider answers `rank(query, sources, limit:)` with creative ids, best
    # first. `sources` are the only rows it may rank: Creative relations that
    # already hold the reader's permissions, comment visibility and tree scope,
    # joined to `search_entries` as `e`. A nil `limit` asks for every match.
    module SemanticProvider
      class << self
        attr_reader :current

        def register(provider)
          @current = provider
        end

        # Meaning is an addition to keyword search, so its failure is not one.
        def rank(query, sources, limit:)
          return [] unless current

          current.rank(query, sources, limit: limit)
        rescue StandardError => e
          Rails.logger.warn("Keyword-only search: semantic ranking failed (#{e.class})")
          []
        end
      end
    end
  end
end
