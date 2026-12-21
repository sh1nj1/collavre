require "test_helper"

class SharedControlsPreviewTest < ViewComponent::TestCase
  test "shared controls render with translated labels in both locales" do
    %i[en ko].each do |locale|
      SharedControlsPreview.examples.each do |example|
        fragment = render_preview(example.to_sym, from: SharedControlsPreview, params: { locale: locale })
        assert_nil fragment.at_css(".translation_missing"), example
        assert_not_empty fragment.css("button, input, li, kbd, .modal-dialog"), example
      end
      modal = render_preview(:integration, from: SharedControlsPreview, params: { locale: locale })
      assert_equal I18n.t!("collavre.comments.close", locale: locale), modal.at_css("#close-github-modal")["aria-label"]
      assert_nil modal.at_css(".integration-choice--readonly input")
    end
  end
end
