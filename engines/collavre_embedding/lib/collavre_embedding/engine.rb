module CollavreEmbedding
  class Engine < ::Rails::Engine
    isolate_namespace CollavreEmbedding

    initializer "collavre_embedding.settings" do
      Collavre::IntegrationSettings::Registry.instance.register(
        :embedding_ollama_url, category: "embedding", sensitive: false
      )
    end

    config.to_prepare do
      Collavre::Search::SemanticProvider.register(CollavreEmbedding::SemanticRanker.new)
    end
  end
end
