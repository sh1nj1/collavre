require "test_helper"

module Collavre
  module PublicDocs
    class SampleDataTest < ActiveSupport::TestCase
      def guide(pages: [ { "title" => "Page", "body" => "Text" } ], **extra)
        { "title" => "Guide", "pages" => pages }.merge(extra.stringify_keys)
      end

      test "accepts one guide or one per language" do
        assert SampleData.valid?(guide)
        assert SampleData.valid?("en" => guide, "ko" => guide)
      end

      test "refuses other shapes" do
        page = { "title" => "Page", "body" => "Text" }
        [ nil, [], {}, "text", guide(extra: 1), guide(title: " "), guide(title: "x" * 201), guide(title: 1),
          guide(pages: []), guide(pages: "x"), guide(pages: [ "x" ]), guide(pages: [ page ] * 21),
          guide(pages: [ page.except("body") ]), guide(pages: [ page.merge("url" => "x") ]),
          guide(pages: [ page.merge("body" => 1) ]), guide(pages: [ page.merge("body" => "x" * 65.kilobytes) ]),
          guide(pages: [ page.merge("body" => "![x](data:image/png;base64,AAAA)") ]),
          { "en" => guide, "fr" => guide }, { "en" => "x" } ].each do |value|
          assert_not SampleData.valid?(value), value.inspect.truncate(120)
        end
      end

      test "the built-in samples are valid" do
        Languages::CODES.each do |code|
          assert SampleData.valid?(I18n.with_locale(code) { SampleData.built_in }), code
        end
      end
    end
  end
end
