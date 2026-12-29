# frozen_string_literal: true

require "test_helper"

class Comments::RoutingBlockTest < ActionDispatch::IntegrationTest
  setup do
    user = users(:one)
    creative = Collavre::Creative.create!(user: user, description: "Chat")
    @comment = creative.comments.create!(user: user, content: "First line\nSecond line", skip_dispatch: true)
  end

  test "only newly blocked messages are folded and keep the complete original" do
    assert_nil render_comment.at_css("details.comment-routing-block")
    @comment.update!(routing_block_reason: "")
    folded = render_comment.at_css("details.comment-routing-block")
    assert_nil folded["open"]
    assert_equal "First line", folded.at_css("summary").text.strip
    assert_equal @comment.content, folded.at_css(".comment-content").text
  end

  test "a reason replaces the first line and is escaped" do
    @comment.update!(routing_block_reason: "<b>filtered</b>")
    summary = render_comment.at_css("details.comment-routing-block summary")
    assert_equal I18n.t("collavre.workflow.hooks.pre_routing_blocked", reason: @comment.routing_block_reason), summary.text
    assert_nil summary.at_css("b")
  end

  private

  def render_comment
    html = ApplicationController.render(partial: "collavre/comments/comment", locals: { comment: @comment })
    Nokogiri::HTML.fragment(html)
  end
end
