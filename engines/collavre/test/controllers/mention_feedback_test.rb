require "test_helper"

class MentionFeedbackTest < ActionDispatch::IntegrationTest
  setup do
    @owner = users(:one)
    @owner.update!(email_verified_at: Time.current)
    post session_path, params: { email: @owner.email, password: "password" }
    @creative = Creative.create!(user: @owner, description: "Chat")
    @two = users(:two)
    @three = users(:three)
    [ @two, @three ].each { |user| user.update!(searchable: true) }
  end

  test "one confirmation for distinct users, including read upgrades, before saving" do
    read = CreativeShare.create!(creative: @creative, user: @two, permission: :read)
    content = "@Two: @Two: @#{@three.email} hello"
    assert_no_difference [ "Comment.count", "CreativeShare.count" ] do
      send_message(content)
      assert_response 428
    end
    prompt = response.parsed_body
    assert_equal [ @two.id, @three.id ].sort.join(","), prompt["feedback_ids"]
    assert_includes prompt["message"], @two.name
    assert_includes prompt["message"], @three.name
    send_message(content, prompt["feedback_ids"])
    assert_response :created
    assert read.reload.feedback?
    assert @creative.has_permission?(@three, :feedback)
    assert_equal 1, @creative.comments.where(content: content).count
  end

  test "private messages skip confirmation and grants even with confirmed ids" do
    [ nil, @two.id.to_s ].each do |ids|
      post creative_comments_path(@creative), params: {
        check_feedback: "1", confirmed_feedback_ids: ids, comment: { content: "@Two: secret", private: true }
      }
      assert_response :created
      assert @creative.comments.last.private?
      assert_empty CreativeShare.where(creative: @creative)
    end
  end

  test "email before name includes both users in confirmation" do
    assert_mixed_mentions("@#{@two.email} @Three: hello")
  end

  test "name before email includes both users in confirmation" do
    assert_mixed_mentions("@Three: @#{@two.email} hello")
  end

  test "an ambiguous name never grants access, even with confirmed ids" do
    @three.update!(name: @two.name.upcase)
    [ nil, [ @two.id, @three.id ].sort.join(",") ].each do |ids|
      send_message("@Two: hi", ids)
      assert_response :created
      assert_empty CreativeShare.where(creative: @creative)
    end
  end

  test "an email identifies one user among namesakes" do
    @three.update!(name: @two.name)
    content = "@Two: @#{@three.email} hi"
    send_message(content)
    assert_response 428
    assert_equal @three.id.to_s, response.parsed_body["feedback_ids"]
    send_message(content, @three.id.to_s)
    assert_response :created
    assert @creative.has_permission?(@three, :feedback)
    assert_not @creative.has_permission?(@two, :feedback)
  end

  test "ignores quotes, code and users with inherited write access" do
    parent = Creative.create!(user: @owner, description: "Parent")
    @creative.update!(parent: parent)
    CreativeShare.create!(creative: parent, user: @two, permission: :write)
    send_message("> @Three: quote\n@Two: `@Three:`")
    assert_response :created
    assert_empty CreativeShare.where(creative: @creative)
  end

  test "changed recipients require new confirmation and never grant arbitrary ids" do
    send_message("@Three: hi", @two.id.to_s)
    assert_response 428
    assert_equal @three.id.to_s, response.parsed_body["feedback_ids"]
    assert_empty CreativeShare.where(creative: @creative)
  end

  test "non admins cannot grant even with matching ids" do
    @creative = Creative.create!(user: @two, description: "Other")
    CreativeShare.create!(creative: @creative, user: @owner, permission: :feedback)
    send_message("@Three: hi", @three.id.to_s)
    assert_response :created
    assert_not @creative.has_permission?(@three, :feedback)
  end

  test "failed save rolls back grants" do
    comment = @creative.comments.build(user: @owner, content: "@Two: hi")
    assert_not Collavre::Comments::MentionFeedback.new(comment).save { false }
    assert_empty CreativeShare.where(creative: @creative)
  end

  test "respects parent block" do
    parent = Creative.create!(user: @owner, description: "Parent")
    @creative.update!(parent: parent)
    CreativeShare.create!(creative: parent, user: @two, permission: :no_access)
    send_message("@Two: hi", @two.id.to_s)
    assert_response :forbidden
    assert_empty @creative.comments
    assert_empty CreativeShare.where(creative: @creative)
  end

  private

  def assert_mixed_mentions(content)
    send_message(content)
    assert_response 428
    ids = [ @two.id, @three.id ].sort.join(",")
    assert_equal ids, response.parsed_body["feedback_ids"]
    send_message(content, ids)
    assert_response :created
    [ @two, @three ].each { |user| assert @creative.has_permission?(user, :feedback) }
  end

  def send_message(content, ids = nil)
    post creative_comments_path(@creative), params: {
      check_feedback: "1", confirmed_feedback_ids: ids, comment: { content: content }
    }
  end
end
