# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/fake_semantic_provider"

module Collavre
  module Search
    class SemanticProviderTest < ActiveSupport::TestCase
      setup { @original = SemanticProvider.current }
      teardown { SemanticProvider.register(@original) }

      test "ranks nothing until an engine registers a provider" do
        SemanticProvider.register(nil)
        assert_empty SemanticProvider.rank("query", [], limit: 5)

        SemanticProvider.register(FakeSemanticProvider.new { [ 3, 1, 2 ] })
        assert_equal [ 3, 1 ], SemanticProvider.rank("query", [], limit: 2)
      end

      test "a failing provider leaves keyword search available" do
        SemanticProvider.register(FakeSemanticProvider.new { raise Errno::ECONNREFUSED })
        assert_empty SemanticProvider.rank("query", [], limit: 5)
      end
    end
  end
end
