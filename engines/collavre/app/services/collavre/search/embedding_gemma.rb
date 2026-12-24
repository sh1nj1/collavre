# frozen_string_literal: true

require "net/http"

module Collavre
  module Search
    # Only a local Ollama instance receives document text or search queries.
    class EmbeddingGemma
      def self.embed(inputs)
        request = Net::HTTP::Post.new("/api/embed", "Content-Type" => "application/json")
        request.body = JSON.generate(model: "embeddinggemma", input: inputs, truncate: true)
        client = Net::HTTP.new("127.0.0.1", 11434, nil)
        client.open_timeout = 1
        client.read_timeout = inputs.one? ? 5 : 90
        response = client.request(request)
        response.value
        vectors = JSON.parse(response.body).fetch("embeddings")
        raise ArgumentError unless vectors.size == inputs.size && vectors.all? { |v| v.size == 768 && v.all?(Numeric) }

        vectors
      end

      def self.query(text)
        embed([ "task: search result | query: #{text}" ]).first
      rescue StandardError => e
        Rails.logger.warn("Keyword-only search: local embedding failed (#{e.class})")
        nil
      end
    end
  end
end
