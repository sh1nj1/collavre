# frozen_string_literal: true

require "test_helper"

class CoreDependenciesTest < ActiveSupport::TestCase
  test "the engine declares the MCP runtime used by its tools" do
    dependencies = Gem.loaded_specs.fetch("collavre").runtime_dependencies
    mcp = dependencies.find { |dependency| dependency.name == "rails_mcp_engine" }
    assert mcp
    assert mcp.requirement.satisfied_by?(Gem.loaded_specs.fetch("rails_mcp_engine").version)
  end
end
