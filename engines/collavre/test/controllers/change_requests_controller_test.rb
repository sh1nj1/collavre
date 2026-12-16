# frozen_string_literal: true

require "test_helper"

class ChangeRequestsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @change_request = Collavre::ChangeRequest.create!(
      creative: creatives(:tshirt), author: @user, repository: "widgets", base_branch: "main",
      head_branch: "feat/x", title: "Add x", body: "Why <b>x</b>", diff: "+<script>x</script>",
      commits: [ "feat: add x\n\nlong body" ]
    )
  end

  test "shows the description, commits and escaped diff to a reader" do
    sign_in_as(@user, password: "password")
    get change_request_path(@change_request)

    assert_response :success
    assert_select "h1", text: /PR ##{@change_request.id}: Add x/
    assert_select "ol li", text: "feat: add x"
    assert_select "pre.change-request-diff", text: "+<script>x</script>"
    assert_select "pre.change-request-diff script", count: 0
  end

  test "shows the merge commit and a placeholder when no diff was uploaded" do
    @change_request.update!(diff: nil, body: nil, commits: [])
    @change_request.transition_to!("merged", merged_by: @user, merge_commit_sha: "abc123")
    sign_in_as(@user, password: "password")
    get change_request_path(@change_request)

    assert_response :success
    assert_includes response.body, "abc123"
    assert_includes response.body, I18n.t("collavre.change_requests.show.no_diff")
  end

  test "refuses a user who cannot read the creative" do
    stranger = Collavre::User.create!(email: "stranger-cr@example.com", name: "Stranger", password: TEST_PASSWORD)
    sign_in_as(stranger)
    get change_request_path(@change_request)

    assert_response :forbidden
  end
end
