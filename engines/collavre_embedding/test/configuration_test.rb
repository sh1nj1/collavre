# frozen_string_literal: true

require_relative "test_helper"

module CollavreEmbedding
  class ConfigurationTest < ActiveSupport::TestCase
    include EmbeddingTestHelper

    test "core uses this engine as its semantic provider" do
      assert_instance_of SemanticRanker, Collavre::Search::SemanticProvider.current
    end

    test "the server address is an integration setting and blank means off" do
      assert_equal "embedding", Collavre::IntegrationSettings::Registry.instance.find(:embedding_ollama_url).category
      Collavre::IntegrationSettings.stub(:fetch, "") { assert_nil CollavreEmbedding.ollama_url }
      Collavre::IntegrationSettings.stub(:fetch, URL) { assert_equal URL, CollavreEmbedding.ollama_url }
    end

    test "without a server or a vector table nothing is ranked and no text is sent" do
      with_ollama(nil) { assert_empty SemanticRanker.new.rank("hello", [], limit: 5) }
      with_ollama { assert_empty SemanticRanker.new.rank("hello", [], limit: 5) }
      assert_not_requested :post, "#{URL}/api/embed"
    end

    test "backfill explains what is missing" do
      with_ollama(nil) { assert_match(/EMBEDDING_OLLAMA_URL/, assert_raises(ArgumentError) { Backfill.run }.message) }
      skip if Collavre::SearchEntry.connection.adapter_name == "PostgreSQL"
      with_ollama { assert_match(/PostgreSQL/, assert_raises(ArgumentError) { Backfill.run }.message) }
    end
  end
end
