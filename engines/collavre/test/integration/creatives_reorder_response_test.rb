require "test_helper"

# POST /creatives/reorder answers with the creatives whose progress the move
# changed. The client that asked is left out of the broadcast and draws the move
# from the rows it already has, so this is how it learns which of the rows above
# the move to read again - including the ones in branches it has not drawn.
class CreativesReorderResponseTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @owner = create_user("reorder-response-owner")
    @collaborator = create_user("reorder-response-collaborator")

    perform_enqueued_jobs do
      @root = Creative.create!(user: @owner, description: "Root", sequence: 0)
      @branch = Creative.create!(user: @owner, parent: @root, description: "Branch", sequence: 0)
      @leaf_a = Creative.create!(user: @owner, parent: @branch, description: "Leaf A", sequence: 0)
      @leaf_b = Creative.create!(user: @owner, parent: @branch, description: "Leaf B", sequence: 1)
      @other = Creative.create!(user: @owner, parent: @root, description: "Other", sequence: 1)
    end
  end

  test "a move between parents names everything above the parent it left and the one it joined" do
    sign_in_as(@owner)

    post reorder_creatives_path, params: {
      dragged_id: @leaf_a.id, target_id: @other.id, direction: "child"
    }, as: :json

    assert_response :ok
    assert_equal [ @root.id, @branch.id, @other.id ].sort, response.parsed_body["ancestor_ids"].sort
    assert_equal @other.id, @leaf_a.reload.parent_id
  end

  test "a move within one parent names nothing" do
    sign_in_as(@owner)

    post reorder_creatives_path, params: {
      dragged_id: @leaf_a.id, target_id: @leaf_b.id, direction: "down"
    }, as: :json

    assert_response :ok
    assert_equal [], response.parsed_body["ancestor_ids"]
    assert_equal [ @leaf_b, @leaf_a ], @branch.reload.children.order(:sequence).to_a
  end

  test "a multi-row move names the parents of the rows that changed parent" do
    sign_in_as(@owner)

    post reorder_creatives_path, params: {
      dragged_ids: [ @leaf_a.id, @other.id ], target_id: @leaf_b.id, direction: "up"
    }, as: :json

    assert_response :ok
    # Leaf A stays under the branch; only Other left the root for it.
    assert_equal [ @root.id, @branch.id ].sort, response.parsed_body["ancestor_ids"].sort
    assert_equal [ @leaf_a, @other, @leaf_b ], @branch.reload.children.order(:sequence).to_a
  end

  test "a move to the top level names what is above the parent it left" do
    sign_in_as(@owner)

    post reorder_creatives_path, params: {
      dragged_id: @leaf_a.id, target_id: @root.id, direction: "down"
    }, as: :json

    assert_response :ok
    assert_equal [ @root.id, @branch.id ].sort, response.parsed_body["ancestor_ids"].sort
    assert_nil @leaf_a.reload.parent_id
  end

  test "creatives the user cannot read are not named" do
    perform_enqueued_jobs { CreativeShare.create!(creative: @branch, user: @collaborator, permission: :write) }
    sign_in_as(@collaborator)

    post reorder_creatives_path, params: {
      dragged_id: @leaf_a.id, target_id: @leaf_b.id, direction: "child"
    }, as: :json

    assert_response :ok
    assert_equal [ @branch.id, @leaf_b.id ].sort, response.parsed_body["ancestor_ids"].sort
  end

  test "a rejected move names nothing" do
    sign_in_as(@collaborator)

    post reorder_creatives_path, params: {
      dragged_id: @leaf_a.id, target_id: @other.id, direction: "child"
    }, as: :json

    assert_response :forbidden
    assert_empty response.body
  end

  private

  def create_user(handle)
    User.create!(
      email: "#{handle}@example.com",
      password: TEST_PASSWORD,
      name: handle,
      email_verified_at: Time.current,
      notifications_enabled: false
    )
  end
end
