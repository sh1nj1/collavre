# frozen_string_literal: true

require "faraday/net_http"

module Collavre
  class AiClient
    # SSE keepalive comments disappear before RubyLLM yields a parsed chunk.
    class StreamingAdapter < Faraday::Adapter::NetHttp
      def call(env)
        callback = env.request.on_data
        return super unless callback

        env.request.on_data = lambda do |data, *args|
          result = callback.call(data, *args)
          ActivityRecordingError.record! unless data.empty?
          result
        end
        super
      ensure
        env.request.on_data = callback
      end
    end
  end
end
