require "test_helper"

class ApprovalActionsCssTest < ActiveSupport::TestCase
  test "cancel uses primary text on a neutral outline in chat and inbox" do
    css = Collavre::Engine.root.join("app/assets/stylesheets/collavre/comments_popup/message_actions.css").read
    selector = Regexp.escape(":is(.approval-decisions, .attention-actions) .cancel-comment-btn")
    normal = css[/#{selector}\s*\{([^}]+)\}/, 1]
    hover = css[/#{selector}:hover\s*\{([^}]+)\}/, 1]

    assert_includes normal, "color: var(--text-primary);"
    assert_includes normal, "background: transparent;"
    assert_includes normal, "border: 1px solid var(--border-color);"
    assert_includes hover, "background: var(--surface-hover);"
  end
end
