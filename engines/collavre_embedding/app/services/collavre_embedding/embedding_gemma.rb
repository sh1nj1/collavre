# frozen_string_literal: true

require "net/http"

module CollavreEmbedding
  # Turns text into EmbeddingGemma vectors. The prompts, vector size and distance
  # limit belong to this model, so another model needs its own class and table.
  # Only the configured Ollama server receives document text or search queries.
  class EmbeddingGemma
    MODEL = "embeddinggemma"
    DIMENSIONS = 768

    def self.query(text)
      embed([ "task: search result | query: #{text}" ], read_timeout: 5).first
    end

    def self.documents(entries)
      embed(entries.map { |entry| "title: #{entry.context.presence || 'none'} | text: #{entry.body}" }, read_timeout: 90)
    end

    def self.embed(inputs, read_timeout:)
      uri = URI("#{CollavreEmbedding.ollama_url.chomp('/')}/api/embed")
      request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
      request.body = JSON.generate(model: MODEL, input: inputs, truncate: true)
      # The nil proxy keeps the text from passing through an HTTP proxy.
      response = Net::HTTP.start(uri.host, uri.port, nil, use_ssl: uri.scheme == "https",
        open_timeout: 1, read_timeout: read_timeout) { |http| http.request(request) }
      response.value
      vectors = JSON.parse(response.body).fetch("embeddings")
      raise ArgumentError, "unexpected embeddings" unless vectors.size == inputs.size && vectors.all? { |vector| valid?(vector) }

      vectors
    end
    private_class_method :embed

    def self.valid?(vector) = vector.size == DIMENSIONS && vector.all?(Numeric)
    private_class_method :valid?
  end
end
