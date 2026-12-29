# frozen_string_literal: true

module Collavre
  module PublicDocs
    # The optional engine that translates public pages. It registers itself in a
    # to_prepare block; without one, readers see the original text.
    #
    # A provider answers `translate(rows, locale, request:)` with the translated
    # HTML by creative id and the number of rows still being translated, and
    # `search(scope, query, locale)` with the ids whose translation matches.
    module Translations
      NONE = [ {}, 0 ].freeze

      class << self
        attr_reader :current

        def register(provider)
          @current = provider
        end

        # +request+ also starts the translations that do not exist yet.
        def translate(rows, locale, request: true)
          return NONE unless current && locale && rows.any?

          guarded(NONE) { current.translate(rows, locale, request: request) }
        end

        def search(scope, query, locale)
          return [] unless current && locale

          guarded([]) { current.search(scope, query, locale) }
        end

        private

        # A failing translation must not take the original page down.
        def guarded(fallback)
          yield
        rescue StandardError => error
          Rails.logger.warn("Public docs shown untranslated: #{error.class}")
          fallback
        end
      end
    end
  end
end
