Rails.application.config.to_prepare do
  if defined?(Collavre::AiClient)
    Collavre::AiClient.register_adapter("openclaw", CollavreOpenclaw::OpenclawAdapter)

    # OpenClaw uses stateful, incremental sessions and appears in the AI-agent
    # vendor dropdown. Register both into core so core needs no OpenClaw name of
    # its own to decide session support or list the vendor. Both registrations
    # are idempotent, so re-running on reload is safe.
    if Collavre::AiClient.respond_to?(:register_session_vendor)
      Collavre::AiClient.register_session_vendor("openclaw")
    end
    if Collavre::AiClient.respond_to?(:register_vendor_option)
      Collavre::AiClient.register_vendor_option("OpenClaw", "openclaw")
    end
  end
end
