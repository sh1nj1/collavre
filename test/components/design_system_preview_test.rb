require "test_helper"

class DesignSystemPreviewTest < ViewComponent::TestCase
  test "color samples use live tokens, translated usage and shared controls" do
    %w[en ko].each do |language|
      preview = render_preview(:colors, from: DesignSystemPreview, params: { language: language })
      assert_equal I18n.t!("lookbook_examples.colors.title", locale: language), preview.at_css("h1").text
      assert_equal "12", preview.at_css(".badge").text
      assert_equal 3, preview.css("button.btn").size
      samples = preview.css(".palette-grid .palette-row")
      assert_equal 15, samples.size
      samples.each do |row|
        token = row.at_css("code").text
        assert_equal "background: var(#{token})", row.at_css(".palette-sample")["style"]
        assert_includes row.text, I18n.t!("lookbook_examples.colors.#{token.delete_prefix("--")}", locale: language)
      end
    end
  end
end
