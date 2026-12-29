# frozen_string_literal: true

require "test_helper"

module Collavre
  module Tools
    # The template_sample input on creative_create_service and creative_update_service.
    class CreativeTemplateSampleTest < ActiveSupport::TestCase
      SOURCE = "Coffee\n\n```liquid\n<main>\n<h1>{{ current.label | escape }}</h1>\n{% for item in sections %}\n" \
        "<section>{{ item.description }}</section>\n{% endfor %}\n</main>\n```"

      setup do
        Current.user = users(:one)
        @parent = Creative.create!(user: users(:one), description: "Templates")
        @sample = { "title" => "Coffee", "pages" => [ { "title" => "Beans", "body" => "## Origin\n\nKenya" } ] }
      end

      teardown { Current.user = nil }

      def create(**args)
        CreativeCreateService.new.call(parent_id: @parent.id, description: SOURCE, creative_type: "template", **args)
      end

      def update(id, **args) = CreativeUpdateService.new.call(id: id, **args)

      def error(key) = I18n.t("collavre.tools.creative_type_fields.errors.#{key}")

      test "an agent can create the built-in Docs layout by name" do
        result = create(description: "Docs", template_sample: @sample)
        assert result[:success], result.inspect
        template = Creative.find(result[:id])
        assert_equal "template", template.creative_type
        assert_equal Collavre::Engine.root.join("app/views/collavre/creatives/docs.liquid").read,
          PublicDocs::TemplateSource.read(template) { false }
      end

      test "a template is stored whole together with its sample" do
        result = create(template_sample: @sample)
        assert result[:success], result.inspect
        template = Creative.find(result[:id])
        assert_equal "template", template.creative_type
        assert_equal SOURCE, template.data["markdown_source"]
        assert_equal @sample, template.data["template_sample"]
        assert_empty template.children
        assert_includes PublicDocs::TemplateSource.read(template) { true }, "endfor"
      end

      test "a layout update keeps the template whole and can replace the sample alone" do
        id = create(template_sample: @sample)[:id]
        source = SOURCE.sub("<main>", "<main class='x'>")
        assert update(id, description: source)[:success]
        assert_empty Creative.find(id).children
        assert_equal source, Creative.find(id).data["markdown_source"]
        assert_equal @sample, Creative.find(id).data["template_sample"]

        replacement = @sample.merge("title" => "Tea")
        assert update(id, template_sample: replacement)[:success]
        assert_equal "Tea", Creative.find(id).data.dig("template_sample", "title")
        assert_equal source, Creative.find(id).data["markdown_source"]
      end

      test "a creative can become a template and get a sample in one update" do
        plain = Creative.create!(user: users(:one), parent: @parent, description: "Plain")
        assert update(plain.id, description: SOURCE, creative_type: " Template ", template_sample: @sample)[:success]
        plain.reload
        assert_equal [ "template", @sample ], plain.data.values_at("kind", "template_sample")
        assert_empty plain.children
      end

      test "leaving the template type splits long content again" do
        id = create[:id]
        assert update(id, description: "Title\nA\nB\nC\nD\nE", creative_type: "")[:split]
      end

      test "a sample needs a template and a valid shape" do
        assert_no_difference -> { Creative.count } do
          assert_equal error(:template_type_required), create(creative_type: "project", template_sample: @sample)[:error]
          assert_equal error(:invalid_template_sample), create(template_sample: { "title" => "x" })[:error]
        end
        id = create[:id]
        assert_equal error(:invalid_template_sample), update(id, template_sample: {})[:error]
        assert_equal error(:template_type_required), update(id, creative_type: "", template_sample: @sample)[:error]
        assert_equal error(:template_type_required), update(@parent.id, template_sample: @sample)[:error]
        assert_equal "template", Creative.find(id).creative_type
      end

      test "approval reports a bad sample before asking and accepts a whole template" do
        service = CreativeCreateService.new
        args = { description: SOURCE, creative_type: "template" }
        assert_nil service.approval_error(args.merge(template_sample: @sample))
        assert_equal error(:invalid_template_sample), service.approval_error(args.merge(template_sample: {}))[:error]
      end

      test "a sample is refused where review applies" do
        id = create[:id]
        Creatives::AiWritePolicy.stub(:review_required?, true) do
          assert_equal error(:type_under_review), update(id, template_sample: @sample)[:error]
        end
        assert_nil Creative.find(id).data["template_sample"]
      end
    end
  end
end
