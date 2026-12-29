require "test_helper"

class DesignSystemPreviewTest < ViewComponent::TestCase
  test "color samples use live tokens, translated usage and shared controls" do
    %w[en ko].each do |language|
      preview = render_preview(:colors, from: DesignSystemPreview, params: { language: language })
      assert_equal I18n.t!("lookbook_examples.colors.title", locale: language), preview.at_css("h1").text
      assert_equal "12", preview.at_css(".badge").text
      assert_equal 3, preview.css("button.btn").size
      assert_equal "--creative-header-progress: 60%", preview.at_css(".creative-header-progress")["style"]
      assert_equal "--context-progress: 60%", preview.at_css(".agent-run-options-context-bar")["style"]
      assert preview.at_css(".subscription-period progress[max='100'][value='60']")
      %w[chat_progress token_usage remaining].each do |key|
        assert_includes preview.at_css(".palette").text, I18n.t!("lookbook_examples.colors.#{key}", locale: language)
      end
      samples = preview.css(".palette-grid .palette-row")
      css = Rails.root.join("engines/collavre/app/assets/stylesheets/collavre/design_tokens.css").read
      # Top-level declarations exclude legacy aliases nested in the system dark-mode fallback.
      colors = css.scan(/^  --([\w-]+):\s*(?:#|light-dark\(|white|oklch\(|rgba?\(|hsl\(|color-mix\(|var\(--(?:color-|border-color|surface-|text-(?:primary|muted)|notice-))/).flatten.uniq
      assert_equal colors.sort, samples.map { |row| row["id"] }.sort
      assert_equal samples.map { |row| "##{row['id']}" }, preview.css(".palette-index a").map { |link| link["href"] }
      samples.each do |row|
        token = row.at_css("code").text
        assert_equal "--#{row['id']}", token
        assert_equal "background: var(#{token})", row.at_css(".palette-sample")["style"]
        assert_includes row.text, I18n.t!("lookbook_examples.colors.#{token.delete_prefix("--")}", locale: language)
      end
    end
  end
end
