# frozen_string_literal: true

module Collavre
  module ChangeRequests
    # The pull request providers the pr_* tools choose from. Engines register
    # theirs in a to_prepare block; the local provider is always present and is
    # asked last, so it takes whatever no hosting service claims.
    module Registry
      @providers = {}

      class << self
        def register(provider)
          @providers[provider.key.to_sym] = provider
        end

        def providers
          @providers.values + [ local ]
        end

        # @return [[Provider, Provider::Ref]]
        def for_url(url)
          providers.each do |provider|
            ref = provider.ref_for(url.to_s.strip)
            return [ provider, ref ] if ref
          end
          raise ArgumentError, "Invalid PR URL: #{url}"
        end

        def for_repository(topic, repository)
          providers.find { |provider| provider.handles_repository?(topic, repository) }
        end

        private

        def local
          @local ||= LocalProvider.new
        end
      end
    end
  end
end
