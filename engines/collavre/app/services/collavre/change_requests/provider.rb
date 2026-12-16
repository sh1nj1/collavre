# frozen_string_literal: true

module Collavre
  module ChangeRequests
    # What a pull request service has to answer for the common pr_* tools.
    # Each service (GitHub, a local repository, ...) subclasses this, registers
    # with Registry, and overrides the operations it supports. An operation a
    # provider leaves alone raises Unsupported, which the tools report as an
    # ordinary error result.
    #
    # Operations receive the topic the caller is working in and a Ref naming
    # the pull request, and return the hash the tool hands back. Authorizing
    # the caller on the topic is the tool's job; anything narrower (which
    # account may read the repository) is the provider's.
    class Provider
      Ref = Data.define(:repository, :number, :url)

      class Unsupported < StandardError
        def initialize(provider, operation)
          super(provider.unsupported_message(operation))
        end
      end

      OPERATIONS = %i[create details diff commits merge monitor set_state].freeze

      def key
        raise NotImplementedError, "#{self.class} must implement #key"
      end

      # @return [Ref, nil] nil when the URL is not one of this provider's
      def ref_for(_url)
        nil
      end

      # Whether a new pull request for `repository`, opened from `topic`,
      # belongs to this provider.
      def handles_repository?(_topic, _repository)
        false
      end

      OPERATIONS.each do |operation|
        define_method(operation) { |**| raise Unsupported.new(self, operation) }
      end

      def unsupported_message(operation)
        I18n.t("collavre.change_requests.errors.unsupported", provider: key, operation: operation)
      end
    end
  end
end
