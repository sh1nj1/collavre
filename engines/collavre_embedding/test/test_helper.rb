require_relative "../../../test/test_helper"
require "webmock/minitest"
# Allow net connections by default so other engines' tests are not affected.
WebMock.allow_net_connect!

module EmbeddingTestHelper
  URL = "http://127.0.0.1:11434"
  VECTOR = ([ 1.0 ] + Array.new(767, 0.0)).freeze

  def with_ollama(url = URL, &block) = CollavreEmbedding.stub(:ollama_url, url, &block)

  def stub_embeddings(vector = VECTOR, url: "#{URL}/api/embed")
    stub_request(:post, url).to_return do |request|
      inputs = JSON.parse(request.body).fetch("input")
      { body: { embeddings: inputs.map { vector } }.to_json }
    end
  end
end
