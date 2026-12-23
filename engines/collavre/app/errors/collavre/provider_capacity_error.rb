# frozen_string_literal: true

module Collavre
  # Raised out of AiClient#chat, for callers that opt in, when the model
  # provider answered that it is at capacity or overloaded. The fault is
  # outside Collavre and usually clears within minutes, so an agent turn is
  # suspended and retried shortly (AiAgent::GatewayInterruption) instead of
  # ending in an "AI Error" reply that reads like an internal failure.
  class ProviderCapacityError < StandardError
  end
end
