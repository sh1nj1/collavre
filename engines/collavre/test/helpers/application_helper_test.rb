require "test_helper"

class Collavre::ApplicationHelperTest < ActionView::TestCase
  include Collavre::ApplicationHelper

  test "custom themes retain their button colors" do
    colors = legacy_alias_declarations("--color-brand" => "#123456", "--color-danger" => "#a12345")
    assert_equal "#123456", colors["--color-brand-strong"]
    assert_equal "#a12345", colors["--color-danger-text"]
    assert_equal "#a12345", colors["--color-danger-fill"]
    assert_empty legacy_alias_declarations({})
  end

  test "custom dark theme button overrides take precedence over fallback colors" do
    variables = {
      "--color-brand" => "#00ffff", "--color-brand-strong" => "#237a3b",
      "--color-danger" => "#ff0000", "--color-danger-text" => "#ff8999", "--color-danger-fill" => "#b4233b"
    }
    aliases = legacy_alias_declarations(variables)
    assert_empty aliases.keys & variables.keys
    assert_equal "#00ffff", aliases["--color-complete"]
    assert_equal "#ff0000", legacy_alias_declarations(variables.except("--color-danger-fill"))["--color-danger-fill"]
  end

  setup do
    @user = users(:one)
  end

  test "body_theme_class returns dark-mode for dark theme" do
    @user.update!(theme: "dark")
    Current.user = @user
    assert_equal "dark-mode", body_theme_class
  end

  test "body_theme_class returns light-mode for light theme" do
    @user.update!(theme: "light")
    Current.user = @user
    assert_equal "light-mode", body_theme_class
  end

  test "body_theme_class returns light-mode for custom theme" do
    custom = @user.user_themes.create!(name: "Forest", variables: { "--surface-bg" => "#f0f0f0" })
    @user.update!(theme: custom.id.to_s)
    Current.user = @user
    assert_equal "light-mode", body_theme_class
  end

  test "body_theme_class returns empty string when no theme" do
    @user.update!(theme: nil)
    Current.user = @user
    assert_equal "", body_theme_class
  end

  test "body_theme_class returns empty string when no user" do
    Current.user = nil
    assert_equal "", body_theme_class
  end

  test "desktop? recognizes the packaged desktop user agent" do
    @request.headers["HTTP_USER_AGENT"] = "CollavreDesktop/0.1.0"

    assert_predicate self, :desktop?
  end

  test "desktop? ignores browser user agents" do
    @request.headers["HTTP_USER_AGENT"] = "Mozilla/5.0"

    assert_not desktop?
  end

  test "creative description alignment class follows the user preference" do
    @user.update!(justify_creative_descriptions: true)
    Current.user = @user
    assert_equal "creative-description-justified", creative_description_alignment_class

    @user.update!(justify_creative_descriptions: false)
    assert_equal "", creative_description_alignment_class
  end

  test "creative description alignment remains justified without a signed-in user" do
    Current.user = nil
    assert_equal "creative-description-justified", creative_description_alignment_class
  end
end
