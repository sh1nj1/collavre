module CollavreOpenclaw
  class WebsocketClient
    # What happens after a socket closes: which closes are retried, the backoff
    # between attempts, and releasing the callers when no reconnect will follow.
    module Reconnection
      # WebSocket close codes → reconnection policy
      # :reconnect — schedule reconnect with exponential backoff
      # :fatal     — permanent failure (auth, forbidden), don't retry, propagate error
      # :normal    — clean shutdown, no reconnect, no error
      CLOSE_POLICIES = {
        1000 => :normal,      # Normal closure
        1001 => :reconnect,   # Going away (server shutting down)
        1006 => :reconnect,   # Abnormal closure (network issue)
        1008 => :fatal,       # Policy violation (likely auth)
        1011 => :reconnect,   # Internal server error
        4001 => :fatal,       # Auth failure (OpenClaw)
        4003 => :fatal       # Forbidden (OpenClaw)
      }.freeze

      private

      # Determine reconnection policy for a WebSocket close code.
      # Returns :reconnect, :fatal, or :normal.
      def close_policy(code)
        CLOSE_POLICIES[code] || (code.to_i >= 4000 ? :fatal : :reconnect)
      end

      def handle_socket_close(url, event)
        code = event.code
        reason = event.reason
        policy = close_policy(code)
        Rails.logger.info("[CollavreOpenclaw::WS] DISCONNECT gateway=#{url} code=#{code} reason=#{reason} policy=#{policy}")

        unless @handshake_done
          @handshake_done = true
          @handshake_queue&.push({ error: "Connection closed during handshake (code=#{code})" })
        end

        case policy
        when :reconnect
          if @state == :connected || @state == :connecting
            @state = :reconnecting
            schedule_reconnect!
          end
        when :fatal
          @state = :disconnected
          drain_pending_with_error!("Connection closed with fatal code #{code}: #{reason}")
          @on_fatal_close&.call(self)
        when :normal
          @state = :disconnected
          drain_pending_with_error!("Connection closed by gateway")
        end
      end

      # A newer connection attempt owns the client's state; events from the socket
      # it replaced must not disturb it.
      def replaced_socket?(ws)
        @ws && !@ws.equal?(ws)
      end

      def schedule_reconnect!
        max = config.ws_reconnect_max
        if @reconnect_attempts >= max
          @state = :disconnected
          drain_pending_with_error!("Connection lost after #{max} reconnect attempts")
          return
        end

        @reconnect_attempts += 1
        delay = config.ws_reconnect_base_delay * (2**(@reconnect_attempts - 1))
        delay = [ delay, 60 ].min # Cap at 60 seconds

        url = gateway_ws_url
        Rails.logger.info("[CollavreOpenclaw::WS] RECONNECT gateway=#{url} attempt=#{@reconnect_attempts}/#{max} delay=#{delay}s")

        EM.add_timer(delay) do
          next unless @state == :reconnecting # Disconnected, or a caller connected meanwhile

          attempt_reconnect(url)
        end
      end

      def attempt_reconnect(url)
        queue = Queue.new
        do_connect!(queue)
        ws = @ws

        # Handshake result is handled by handle_response which sets @state.
        # Add a timeout to retry if handshake doesn't complete.
        EM.add_timer(config.ws_connect_timeout) do
          unless @handshake_done || replaced_socket?(ws)
            @handshake_done = true
            Rails.logger.warn("[CollavreOpenclaw::WS] RECONNECT gateway=#{url} state=handshake_timeout")
            @ws&.close
            schedule_reconnect!
          end
        end
      rescue StandardError => e
        Rails.logger.error("[CollavreOpenclaw::WS] RECONNECT gateway=#{url} state=fail reason=#{e.message}")
        schedule_reconnect!
      end
    end
  end
end
