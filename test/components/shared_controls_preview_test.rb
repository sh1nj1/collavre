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
      assert modal.at_css("input[type=checkbox][checked]")
      assert modal.at_css("button.btn-primary:not([disabled])")
      assert_nil modal.at_css(".integration-choice--readonly input")
    end
  end

  test "translation examples distinguish original, translated and retry states" do
    %i[en ko].each do |locale|
      source = locale == :ko ? :en : :ko
      preview = render_preview(:translation, from: SharedControlsPreview, params: { locale: locale })
      sections = preview.css("section")
      assert_equal %w[false true true], sections.map { |section| section.at_css("button")["aria-pressed"] }
      assert_equal [ [ source, source ], [ locale, locale ], [ locale, source ] ],
        sections.map { |section| section.css("[lang]").map { |line| line["lang"].to_sym } }
      assert_equal 3, sections.map { |section| section.at_css("p").text.strip }.uniq.size
      assert_equal I18n.t!("lookbook_examples.translation.retry", locale: locale), preview.at_css("#retry-hint").text
      assert_equal I18n.t!("collavre_translation.show_translation", locale: locale),
        preview.at_css('button[aria-describedby="retry-hint"]').text
    end
  end
end
