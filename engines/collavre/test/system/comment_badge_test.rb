require_relative "../application_system_test_case"

class CommentBadgeTest < ApplicationSystemTestCase
  test "only unread conversations display a number" do
    user = User.create!(email: "chat-dot@example.com", name: "Demo", password: SystemHelpers::PASSWORD,
                        email_verified_at: Time.current, notifications_enabled: false)
    empty, read, unread = [ "채팅 없음", "모두 읽음", "읽지 않은 메시지 3개" ].map.with_index do |title, index|
      Creative.create!(user: user, description: title, sequence: index + 1)
    end
    message = Collavre::Comment.create!(creative: read, user: user, content: "Read")
    Collavre::CommentReadPointer.find_or_initialize_by(user: user, creative: read, topic: message.topic)
      .update!(last_read_comment: message)
    3.times { |i| Collavre::Comment.create!(creative: unread, user: users(:one), content: "Message #{i}") }

    sign_in_via_ui(user)
    visit root_path
    assert_selector "#comment-badge-#{empty.id}", visible: :hidden
    dot = find("#comment-badge-#{read.id}")
    assert_equal "View chat", dot.find(:xpath, "..")["aria-label"]
    assert_equal "", dot.text
    assert_equal [ 5, 5 ], [ dot.rect.width, dot.rect.height ]
    brand_color = dot.evaluate_script(<<~JS)
      (() => {
        const sample = document.createElement("span")
        sample.style.backgroundColor = "var(--color-brand)"
        this.after(sample)
        const color = getComputedStyle(sample).backgroundColor
        sample.remove()
        return color
      })()
    JS
    assert_equal brand_color, dot.evaluate_script("getComputedStyle(this).backgroundColor")
    assert_selector "#comment-badge-#{unread.id}", exact_text: "3"
  end
end
