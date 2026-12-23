require "test_helper"

class CatalogPreviewTest < ViewComponent::TestCase
  test "anonymous avatar uses the localized fallback in both languages" do
    %i[en ko].each do |locale|
      image = render_preview(:anonymous, from: AvatarPreview, params: { locale: locale }).at_css("img")
      assert_equal I18n.t!("collavre.comments.anonymous", locale: locale), image["title"]
      assert_equal "", image["alt"]
    end
  end

  test "initials use the display name and requested size" do
    { initial: [ "A", "24" ], korean_initial: [ "김", "48" ] }.each do |scenario, (initial, size)|
      avatar = render_preview(scenario, from: AvatarPreview)
      assert_equal initial, avatar.at_css(".avatar-initial").text.strip
      assert_equal size, avatar.at_css("img")["width"]
    end
  end

  test "unread, read and hidden badges preserve the live update target" do
    { unread: [ "12", "inline-flex" ], read: [ "", "inline-flex" ], hidden: [ "", "none" ] }.each do |scenario, (count, display)|
      badge = render_preview(scenario, from: InboxBadgePreview).at_css("#desktop-inbox-badge")
      assert_equal count, badge.text.strip
      assert_equal "display:#{display}", badge["style"]
    end
  end

  test "the preview layout limits theme classes to light and dark" do
    { "light" => "light", "dark" => "dark", "unknown" => "light" }.each do |theme, expected|
      render_preview(:initial, from: AvatarPreview, params: { lookbook: { display: { theme: theme } } })
      assert_includes Nokogiri::HTML5(rendered_content).at_css("title").text, I18n.t!("app.component_preview")
      assert_equal "#{expected}-mode", Nokogiri::HTML5(rendered_content).at_css("body")["class"]
    end
  end

  test "lookbook is absent outside development" do
    assert_not Rails.application.routes.named_routes.route_defined?(:lookbook)
    assert_not defined?(Lookbook::Engine)
  end
end
