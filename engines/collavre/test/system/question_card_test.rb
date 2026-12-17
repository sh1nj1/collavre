require_relative "../application_system_test_case"

class QuestionCardTest < ApplicationSystemTestCase
  test "answering an agent's question card fills the chat input with quoted answers to send as text" do
    # At this breakpoint the chat popup is narrower than the mobile dialog.
    original_size = page.current_window.size
    resize_window_to(767, 800)
    user = User.create!(email: "question-card@example.com", password: SystemHelpers::PASSWORD,
                        name: "Planner", email_verified_at: Time.current, notifications_enabled: false)
    creative = Creative.create!(description: "Question card chat", user: user)
    card = Collavre::QuestionCard.normalize(title: "Release plan", questions: [
      { header: "Database", question: "Which database should we use?",
        options: [ { label: "PostgreSQL", description: "Managed, scales well", recommended: true }, "SQLite" ] },
      { question: "Which checks must pass?", type: "multiple_choice", options: %w[Lint Tests] },
      { question: "Branch name?", default: "main" },
      { question: "Deploy right away?", type: "confirm", default: false }
    ])
    comment = creative.comments.create!(user: users(:ai_bot), content: Collavre::QuestionCard.markdown(card),
                                        question_card: card, skip_dispatch: true)
    sign_in_via_ui(user)
    visit collavre.creatives_path(id: creative.id, comment_id: comment.id)

    textarea = "#comments-popup #new-comment-form textarea"
    find("#comment_#{comment.id} .question-card-open", text: "Answer questions (4)").click
    assert_selector "#comments-popup > .question-card-dialog .question-card-progress", text: "1 / 4"
    assert_selector ".question-card-option", text: "PostgreSQL"
    assert_selector ".question-card-option .question-card-badge", text: "Recommended"

    find(".question-card-option", text: "PostgreSQL").click
    assert_selector ".question-card-progress", text: "2 / 4"
    find(".question-card-option", text: "Tests").click
    find(".question-card-input").set("Docs build")
    find(".question-card-arrow[aria-label='Next question']").click
    assert_selector ".question-card-progress", text: "3 / 4"
    find(".question-card-arrow[aria-label='Next question']").click
    assert_selector ".question-card-option", text: "No"

    find(".question-card-done").click
    assert_no_selector ".question-card-dialog"
    expected = "> **Database** — Which database should we use?\n\nPostgreSQL\n\n" \
               "> Which checks must pass?\n\nTests, Docs build\n\n"
    assert_equal expected, find(textarea).value

    # The test environment renders no CSRF meta tag, which the chat form reads when sending.
    page.execute_script("document.head.insertAdjacentHTML('beforeend', '<meta name=\"csrf-token\" content=\"test\">')")
    find(textarea).send_keys("Ship it on Friday.")
    find('#comments-popup [data-comments--form-target="submit"]').click
    assert_selector "#comments-list .comment-item blockquote", text: "Which checks must pass?"

    reply = creative.comments.where(user: user).last
    assert_equal "#{expected}Ship it on Friday.", reply.content.gsub("\r\n", "\n")
    assert_nil reply.review_type
  ensure
    resize_window_to(*original_size) if original_size
  end
end
