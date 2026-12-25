require "test_helper"

module Comments
  class PositionWindowTest < ActionDispatch::IntegrationTest
    LIMIT = Collavre::Comments::ListResponse::LIMIT

    setup do
      @user = users(:one)
      @creative = Creative.create!(description: "History", user: @user)
      @topic = Topic.create!(name: "Discussion", creative: @creative, user: @user)
      @comments = Array.new(LIMIT * 2 + 10) do |index|
        @creative.comments.create!(content: "Message #{index}", user: @user, topic: @topic, skip_dispatch: true)
      end
      sign_in_as(@user, password: "password")
    end

    test "returns a page on each side of the position and reports newer messages" do
      position = LIMIT + 5
      load_at(@comments[position], topic_id: @topic.id)

      assert_equal @comments[(position - LIMIT)...(position + LIMIT)].map(&:id), rendered_ids
      assert_equal "true", response.headers["X-Has-Newer-Comments"]
    end

    test "reports no newer messages when the page reaches the latest one" do
      load_at(@comments[-LIMIT], topic_id: @topic.id)

      assert_equal @comments.last.id, rendered_ids.last
      assert_equal "false", response.headers["X-Has-Newer-Comments"]
    end

    test "still loads the surroundings of a deleted message" do
      deleted = @comments.delete_at(LIMIT + 5)
      deleted.destroy!
      load_at(deleted, topic_id: @topic.id)

      assert_equal @comments[5...(LIMIT * 2 + 5)].map(&:id), rendered_ids
    end

    test "stays in All Messages" do
      load_at(@comments.last)

      assert_predicate response.headers["X-Topic-Id"], :blank?
      assert_equal @topic.id.to_s, response.headers["X-Rendered-Topic-Ids"]
    end

    private

    def load_at(comment, **params)
      get creative_comments_path(@creative, position_comment_id: comment.id, **params)
      assert_response :success
    end

    def rendered_ids
      css_select(".comment-item").map { |node| node["data-comment-id"].to_i }
    end
  end
end
