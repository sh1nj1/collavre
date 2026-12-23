# frozen_string_literal: true

module Collavre
  # A custom provider URL is supplied by an agent user but fetched by the
  # proxy with its credentials. Check it here as well as at the proxy boundary
  # so a non-admin user cannot use a login form as an internal-network probe.
  module CustomBaseUrlValidation
    extend ActiveSupport::Concern

    private

    def validate_custom_gateway_base_url!(base_url, allow_private: Current.user.system_admin?)
      return if allow_private

      policy = Collavre::CliProxy::EndpointPolicy.new
      return policy.resolve!(base_url) if policy.safe_literal?(base_url)

      raise Collavre::CliProxy::EndpointPolicy::UnsafeEndpoint
    rescue Collavre::CliProxy::EndpointPolicy::UnsafeEndpoint
      raise Collavre::CliProxy::Client::Error.new(
        t("collavre.agent_connections.errors.insecure_base_url"),
        status: 422,
        code: "insecure_base_url"
      )
    end
  end
end
