# frozen_string_literal: true

module CollavreOpenclaw
  # Both transports may suspend the calling fiber. Callbacks can acquire a
  # new Active Record lease, so release it before returning to the transport.
  module OpenclawTransport
    ProviderWait = Collavre::AiClient::ProviderWait

    private

    def send_websocket
      ProviderWait.release_connection
      client = ConnectionManager.instance.connection_for(@user)
      payload = build_ws_chat_payload

      Rails.logger.info("[CollavreOpenclaw] Sending via WebSocket (session: #{session_key}, first: #{@first_message}, changed: #{@context_changed})")

      ProviderWait.release_connection
      client.chat_send(
        session_key: session_key,
        message: payload[:message],
        attachments: payload[:attachments],
        on_run_id: method(:handle_run_id),
        lifecycle_check: @lifecycle_check
      ) do |event|
        yield event
      ensure
        ProviderWait.release_connection
      end
    end

    def post_stream(payload)
      connection = build_connection
      request_headers = build_headers

      ProviderWait.release_connection
      connection.post do |req|
        req.url api_endpoint
        request_headers.each { |k, v| req.headers[k] = v }
        req.body = payload.to_json

        req.options.on_data = proc do |chunk, _size, env|
          yield chunk, env
        ensure
          ProviderWait.release_connection
        end
      end
    end
  end
end
