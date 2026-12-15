require_relative "../application_system_test_case"

class CommentReactionPickerToggleTest < ApplicationSystemTestCase
  setup do
    @user = User.create!(
      email: "reaction-picker-toggle@example.com",
      password: SystemHelpers::PASSWORD,
      name: "ReactionPickerToggleUser",
      email_verified_at: Time.current,
      notifications_enabled: false
    )
    @creative = Creative.create!(description: "Root", user: @user)
    @comment = Comment.create!(creative: @creative, user: @user, content: "React to me")

    resize_window_to
    sign_in_via_ui(@user)
    visit root_path
    assert_selector "#creative-#{@creative.id}", wait: 5
    find("#creative-#{@creative.id}").hover
    within("#creative-#{@creative.id}") { find(".comments-btn").click }
    assert_selector "#comments-popup", visible: :visible, wait: 5
    @message = find("#comments-popup [data-comment-id='#{@comment.id}']", match: :first)
  end

  test "the add reaction button opens and closes the picker" do
    click_reaction_trigger
    assert_selector "#global-reaction-picker", visible: :visible
    assert_selector ".add-reaction-btn[aria-expanded='true']", visible: :all

    click_reaction_trigger
    assert_no_selector "#global-reaction-picker", visible: :visible
    assert_selector ".add-reaction-btn[aria-expanded='false']", visible: :all
  end

  test "picking an emoji twice adds then removes the reaction" do
    click_reaction_trigger
    within("#global-reaction-picker") { find("[data-emoji='👍']").click }
    assert_selector ".comment-reaction.reacted[data-emoji='👍']"
    assert_equal 1, @comment.comment_reactions.count

    click_reaction_trigger
    assert_selector "#global-reaction-picker [data-emoji='👍'].reacted[aria-pressed='true']"
    within("#global-reaction-picker") { find("[data-emoji='👍']").click }
    assert_no_selector ".comment-reaction[data-emoji='👍']"
    assert_equal 0, @comment.comment_reactions.count
  end

  private

  def click_reaction_trigger
    @message.hover
    @message.find(".add-reaction-btn", visible: :all).click
  end
end
