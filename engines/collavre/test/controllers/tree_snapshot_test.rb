require "test_helper"

class TreeSnapshotTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in_as(@user, password: "password")
    @root = Creative.create!(user: @user, description: "Root", sequence: 900)
    @url = collavre.creatives_path(format: :json, id: @root.id)
  end

  test "ordinary requests receive no snapshot key" do
    get @url
    assert_response :success
    assert_nil response.headers["X-Tree-Key"]
  end

  test "a snapshot cannot recover content after access is revoked" do
    owner = users(:two)
    root = Creative.create!(user: owner, description: "Shared tree")
    Creative.create!(user: owner, parent: root, description: "Private child")
    share = CreativeShare.create!(creative: root, user: @user, permission: :read)
    url = collavre.creatives_path(format: :json, id: root.id)
    get url, headers: { "X-Tree-Snapshot" => "miss" }
    assert_response :ok
    assert_includes response.body, "Private child"
    version = response.headers.fetch("X-Tree-Version")
    key = response.headers.fetch("X-Tree-Key")
    share.destroy!
    get url, headers: { "X-Tree-Snapshot" => version }
    assert_not_equal 204, response.status
    assert_not_equal key, response.headers["X-Tree-Key"]
    assert_not_includes response.body, "Private child"
  end

  test "only identical authorized JSON can reuse a snapshot" do
    get @url, headers: { "X-Tree-Snapshot" => "miss" }
    assert_response :ok
    key = response.headers.fetch("X-Tree-Key")
    tag = response.headers.fetch("X-Tree-Version")
    assert_equal Digest::SHA256.hexdigest(response.body), response.headers["X-Tree-Digest"]
    assert_includes response.headers["Cache-Control"], "no-store"

    get @url, headers: { "X-Tree-Snapshot" => tag }
    assert_response :no_content
    assert_equal key, response.headers["X-Tree-Key"]
    assert_empty response.body

    child = Creative.create!(user: @user, parent: @root, description: "New", sequence: 1)
    get @url, headers: { "X-Tree-Snapshot" => tag }
    assert_response :ok
    assert_not_equal key, response.headers["X-Tree-Key"]
    assert_equal [ child.id ], response.parsed_body.fetch("creatives").pluck("id")
    populated = response.headers.fetch("X-Tree-Version")
    get @url, headers: { "X-Tree-Snapshot" => populated }
    assert_response :no_content
  end
end
