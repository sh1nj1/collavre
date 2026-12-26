require "test_helper"

module Collavre
  module Tools
    class CreativeProgressSchemaTest < ActiveSupport::TestCase
      test "creative tools expose optional progress values as numbers" do
        {
          CreativeCreateService => %w[progress],
          CreativeUpdateService => %w[progress],
          CreativeRetrievalService => %w[progress_min progress_max]
        }.each do |service, fields|
          schema = ToolSchema::Builder.build(service)
          tool = ToolSchema::RubyLlmFactory.build(service, schema).new
          json = tool.respond_to?(:params_schema) ? tool.params_schema : tool.parameters_schema
          fields.each do |field|
            assert_equal "number", json.dig("properties", field, "type"), "#{service} #{field}"
            refute_includes Array(json["required"]), field
          end
        end
      end
    end
  end
end
