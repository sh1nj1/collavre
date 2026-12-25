require "collavre_embedding/version"
require "collavre_embedding/engine"

module CollavreEmbedding
  # The engine is loaded wherever it is present, so it stays off until an
  # operator names the Ollama server that may receive search text.
  def self.ollama_url
    Collavre::IntegrationSettings.fetch(:embedding_ollama_url).presence
  end
end
