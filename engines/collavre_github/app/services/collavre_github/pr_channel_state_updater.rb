# frozen_string_literal: true

module CollavreGithub
  # The state transition is the same for every pull request provider, so it
  # lives in the core engine. Kept under this name for the webhook and polling
  # code that already calls it.
  PrChannelStateUpdater = ::Collavre::ChangeRequests::ChannelStateUpdater
end
