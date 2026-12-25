# frozen_string_literal: true

require_relative "test_helper"

module CollavreEmbedding
  class EmbeddingGemmaTest < ActiveSupport::TestCase
    include EmbeddingTestHelper

    test "sends the query to the configured server only" do
      request = stub_embeddings(url: "https://ollama.internal:8443/base/api/embed")
        .with(body: hash_including(model: "embeddinggemma", input: [ "task: search result | query: hello" ]))
      with_ollama("https://ollama.internal:8443/base/") { assert_equal VECTOR, EmbeddingGemma.query("hello") }
      assert_requested request
    end

    test "rejects vectors of another size and failed responses" do
      stub_embeddings([ 1.0 ])
      with_ollama { assert_raises(ArgumentError) { EmbeddingGemma.query("hello") } }
      stub_request(:post, "#{URL}/api/embed").to_return(status: 500)
      with_ollama { assert_raises(Net::HTTPFatalError) { EmbeddingGemma.query("hello") } }
    end
  end
end
