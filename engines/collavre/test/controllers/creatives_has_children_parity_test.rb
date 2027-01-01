require "test_helper"

# `has_children` drives the expand toggle, and the toggle's target is a separate
# request (Creatives#children). The two answers are now derived by different code
# — a batched presence scan for the flag, `children_with_permission` for the
# expansion — so they have to be pinned to each other.
#
# Drift in either direction is a real bug: a toggle whose expansion comes back
# empty tells the user that children exist which they are not allowed to see,
# and a missing toggle hides a subtree they can reach.
class CreativesHasChildrenParityTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @other = users(:two)
    sign_in_as(@user, password: "password")

    @root = Creative.create!(user: @user, description: "Parity root", sequence: 900)
  end

  test "a child the user cannot read grants no toggle" do
    node = Creative.create!(user: @user, parent: @root, description: "node", sequence: 1)
    Creative.create!(user: @other, parent: node, description: "someone else's", sequence: 1)

    assert_equal false, has_children?(node), "an unreadable child must not surface a toggle"
    assert_empty expand(node), "sanity: expanding really does show nothing"
  end

  test "a readable child grants a toggle that expands to it" do
    node = Creative.create!(user: @user, parent: @root, description: "node", sequence: 1)
    child = Creative.create!(user: @user, parent: node, description: "mine", sequence: 1)

    assert_equal true, has_children?(node)
    assert_equal [ child.id ], expand(node).map { |n| n["id"] }
  end

  test "an archived-only child grants no toggle unless archived rows are shown" do
    node = Creative.create!(user: @user, parent: @root, description: "node", sequence: 1)
    child = Creative.create!(user: @user, parent: node, description: "archived", sequence: 1)
    child.archive!

    assert_equal false, has_children?(node)
    assert_empty expand(node)
    assert_equal true, has_children?(node, show_archived: true)
    assert_equal [ child.id ], expand(node, show_archived: true).pluck("id")
  end

  test "expanding a mixed branch hides archived siblings by default" do
    node = Creative.create!(user: @user, parent: @root, description: "node", sequence: 1)
    active = Creative.create!(user: @user, parent: node, description: "active", sequence: 1)
    archived = Creative.create!(user: @user, parent: node, description: "archived", sequence: 2)
    archived.archive!

    assert_equal [ active.id ], expand(node).pluck("id")
    get collavre.creatives_path(format: :json, id: @root.id, show_archived: true)
    assert_response :success
    branch = response.parsed_body.fetch("creatives").find { |row| row["id"] == node.id }
    get branch.fetch("children_container").fetch("load_url"), as: :json
    assert_response :success
    assert_equal [ active.id, archived.id ], response.parsed_body.fetch("creatives").pluck("id")
  end

  # Children of a linked shell hang off the origin, not the shell row, so a
  # presence lookup keyed on the shell's own id would report every shell childless.
  test "a linked shell reports the origin's children" do
    origin = Creative.create!(user: @user, description: "origin", sequence: 901)
    Creative.create!(user: @user, parent: origin, description: "origin child", sequence: 1)
    shell = Creative.create!(user: @user, parent: @root, origin: origin, description: "shell", sequence: 2)

    assert_equal true, has_children?(shell)
  end

  test "a childless node grants no toggle" do
    node = Creative.create!(user: @user, parent: @root, description: "leaf", sequence: 1)

    assert_equal false, has_children?(node)
  end

  test "clearing a tree search restores lazy branches even when the display mode remains" do
    branch = Creative.create!(user: @user, parent: @root, description: "Branch")
    match = Creative.create!(user: @user, parent: branch, description: "Needle")
    path = collavre.creatives_path(format: :json, id: @root.id)
    headers = { "X-Tree-Page" => "1" }

    get path, params: { search_mode: "tree", search: "Needle" }, headers: headers
    assert_response :success
    assert_equal [ match.id ], response.parsed_body.dig("creatives", 0, "children_container", "nodes").pluck("id")

    get path, headers: headers
    assert_response :success
    normal = response.parsed_body
    assert_empty normal.dig("creatives", 0, "children_container", "nodes")

    [ { search_mode: "tree" }, { search_mode: "tree", search: "" } ].each do |params|
      get path, params: params, headers: headers
      assert_response :success
      assert_equal normal, response.parsed_body
    end
  end

  test "a collapsed progress branch opens with the filter, permissions, order and roll-up of its page" do
    branch = Creative.create!(user: @user, parent: @root, description: "Branch", sequence: 1)
    later, nested = [ 2, 1 ].map { |i| Creative.create!(user: @user, parent: branch, description: "Row", sequence: i) }
    leaf = Creative.create!(user: @user, parent: nested, description: "Leaf", progress: 0.4)
    Creative.create!(user: @user, parent: nested, description: "Done", progress: 1.0)
    Creative.create!(user: @user, parent: branch, description: "Done", progress: 1.0, sequence: 3)
    Creative.create!(user: @other, parent: branch, description: "Hidden", sequence: 4)

    [ @root.id, nil ].each do |id|
      rows = filtered_rows(id: id)
      row = rows.find { |node| node["id"] == (id ? branch.id : @root.id) }
      refute row.dig("children_container", "loaded")
      assert_empty row.dig("children_container", "nodes")
      row = open_branch(row).sole unless id

      children = open_branch(row)
      assert_equal [ nested.id, later.id ], children.pluck("id")
      assert_equal [ row["level"] + 1 ], children.pluck("level").uniq
      assert_equal [ true, false ], children.pluck("has_children")
      assert_includes children.first.dig("templates", "progress_html"), "70%"
      assert_equal [ leaf.id ], open_branch(children.first).pluck("id")
    end
  end

  test "an opened progress branch pages through every match once" do
    branch = Creative.create!(user: @user, parent: @root, description: "Branch")
    ids = insert_children(branch, 120) { |i| { sequence: 1, progress: i.even? ? 0.0 : 1.0 } }
    open_ids = Creative.where(id: ids, progress: 0.0).order(:id).pluck(:id)

    url = filtered_rows(id: @root.id).sole.dig("children_container", "load_url")
    get url, headers: { "X-Tree-Page" => "1" }, as: :json
    first = response.parsed_body
    # The "more" button follows the cursor without the page header.
    get url, params: { cursor: first.fetch("next_cursor") }, as: :json
    assert_equal open_ids, (first.fetch("creatives") + response.parsed_body.fetch("creatives")).pluck("id")
    refute response.parsed_body.key?("next_cursor")
  end

  test "opening a branch keeps the search scope of the page it was rendered on" do
    inner_origin = Creative.create!(user: @user, description: "Inner origin")
    Creative.create!(user: @user, parent: inner_origin, description: "Beyond the page scope")
    origin = Creative.create!(user: @user, description: "Origin")
    inner = Creative.create!(user: @user, parent: origin, origin: inner_origin, description: "Inner link")
    shell = Creative.create!(user: @user, parent: @root, origin: origin, description: "Link")

    # Searching from the link itself reaches one link further than the page did.
    row = filtered_rows(id: @root.id).find { |node| node["id"] == shell.id }
    child = open_branch(row).sole
    assert_equal inner.id, child["id"]
    refute child["has_children"]
  end

  test "opening a filtered branch requires access to the page it was rendered on" do
    branch = Creative.create!(user: @user, parent: @root, description: "Branch")
    Creative.create!(user: @user, parent: branch, description: "Task")
    hidden = Creative.create!(user: @other, description: "Hidden")

    get collavre.children_creative_path(branch, format: :json, max_progress: "0.99", filter_root_id: hidden.id)
    assert_response :forbidden
  end

  test "a visitor opens a branch of a global progress search" do
    child = Creative.create!(user: @user, parent: @root, description: "Child")
    leaf = Creative.create!(user: @user, parent: child, description: "Leaf")
    CreativeShare.create!(creative: child, user: nil, permission: :read)
    sign_out

    url = collavre.children_creative_path(child, format: :json, max_progress: "0.99", filter_root_id: "")
    get url, headers: { "X-Tree-Page" => "1" }
    assert_response :success
    assert_equal [ leaf.id ], response.parsed_body.fetch("creatives").pluck("id")
  end

  test "a branch opened by hand returns saved expansions whole" do
    branch = Creative.create!(user: @user, parent: @root, description: "Branch")
    nested = Creative.create!(user: @user, parent: branch, description: "Nested")
    count = Collavre::Creatives::ChildPage::CONTINUATION_ROW_TARGET + 1
    insert_children(nested, count) { |i| { sequence: i } }

    [ @root.id, nil ].each do |id|
      UserCreativePreference.create!(user: @user, creative_id: id, expanded_status: { nested.id.to_s => true })
      row = filtered_rows(id: id).find { |node| node["id"] == (id ? branch.id : @root.id) }
      row = open_branch(row).sole unless id
      # The expansion control resumes only its own list, never a nested one.
      assert_equal count, open_branch(row).sole.dig("children_container", "nodes").size
      refute response.parsed_body.key?("branches")
    end
  end

  test "collapsed matches do not use up the first progress page" do
    branches = Array.new(3) { |i| Creative.create!(user: @user, parent: @root, description: "Branch", sequence: i) }
    branches.each { |branch| insert_children(branch, 60) { |i| { sequence: i } } }

    assert_equal branches.map(&:id), filtered_rows(id: @root.id).pluck("id")
    refute response.parsed_body.dig("pagination", "has_more")
  end

  test "global progress continuations recheck permissions and membership" do
    branch = Creative.create!(user: @user, parent: @root, description: "Branch")
    task = Creative.create!(user: @user, parent: branch, description: "Task", progress: 0.0)
    private_root = Creative.create!(user: @other, description: "Private")
    path = collavre.children_creative_path(branch, format: :json, level: 2, max_progress: "0.99")
    headers = { "X-Tree-Page" => "1" }

    get path, params: { tree_root_id: private_root.id }, headers: headers
    assert_response :forbidden
    get path, params: { tree_root_id: "" }, headers: headers
    assert_response :success
    assert_equal [ task.id ], response.parsed_body.fetch("creatives").pluck("id")

    Creative.where(id: [ branch.id, task.id ]).update_all(progress: 1.0)
    get path, params: { tree_root_id: "" }, headers: headers
    assert_response :success
    assert_empty response.parsed_body.fetch("creatives")
  end

  test "progress pages resume inside a branch with the original filter and then resume siblings" do
    branch = Creative.create!(user: @user, parent: @root, description: "Branch", sequence: 1)
    matches = Array.new(42) do |i|
      Creative.create!(user: @user, parent: branch, description: "Done", progress: 1.0, sequence: i)
    end
    Creative.create!(user: @user, parent: branch, description: "Open", progress: 0.0, sequence: 43)
    Creative.create!(user: @other, parent: branch, description: "Hidden", progress: 1.0, sequence: 44)
    sibling = Creative.create!(user: @user, parent: @root, description: "Sibling", progress: 1.0, sequence: 2)
    UserCreativePreference.create!(user: @user, creative: @root, expanded_status: { branch.id.to_s => true })
    path = collavre.creatives_path(format: :json, id: @root.id, min_progress: 1, max_progress: 1)
    headers = { "X-Tree-Page" => "1" }

    get path
    assert_response :success
    full = response.parsed_body.fetch("creatives")
    assert_equal matches.map(&:id), full.first.dig("children_container", "nodes").pluck("id")
    get path, headers: headers
    assert_response :success
    page = response.parsed_body
    container = page.dig("creatives", 0, "children_container")
    assert_equal matches.first(39).map(&:id), container.fetch("nodes").pluck("id")
    cursor = page.dig("pagination", "branches", 0, "next_cursor")
    get container.fetch("load_url"), params: { tree_root_id: @root.id, cursor: cursor }, headers: headers, as: :json
    assert_response :success
    assert_equal matches.last(3).map(&:id), response.parsed_body.fetch("creatives").pluck("id")
    get path, params: { cursor: page.dig("pagination", "next_cursor") }, headers: headers
    assert_response :success
    assert_equal [ sibling.id ], response.parsed_body.fetch("creatives").pluck("id")
    refute response.parsed_body.dig("pagination", "has_more")
  end

  test "direct tree pages preserve order and permissions across a tied cursor" do
    Creative.create!(user: @other, parent: @root, description: "Hidden")
    Creative.create!(user: @user, parent: @root, description: "Archived", archived_at: Time.current)
    ids = Creative.insert_all!(Array.new(52) do
      { user_id: @user.id, parent_id: @root.id, description: "Visible", sequence: 3 }
    end).rows.flatten.sort
    Creative.where(parent_id: @root.id).update_all(sequence: 3)
    path = collavre.creatives_path(format: :json, id: @root.id)
    headers = { "X-Tree-Page" => "1" }
    get path, headers: headers
    assert_response :success
    page = response.parsed_body
    assert_equal ids.first(50), page.fetch("creatives").pluck("id")
    assert page.dig("pagination", "has_more")
    Creative.find(ids.first).destroy!
    get path, params: { cursor: page.dig("pagination", "next_cursor") }, headers: headers
    assert_response :success
    assert_equal ids.last(2), response.parsed_body.fetch("creatives").pluck("id")
    refute response.parsed_body.fetch("pagination").fetch("has_more")

    get path
    assert_equal ids.drop(1), response.parsed_body.fetch("creatives").pluck("id")
    refute response.parsed_body.key?("pagination")
    get path, params: { workspace_tree: "1" }, headers: headers
    assert_equal ids.drop(1), response.parsed_body.fetch("creatives").pluck("id")
  end

  test "a partial expanded branch resumes before the next sibling" do
    branches = Array.new(3) { |i| Creative.create!(user: @user, parent: @root, description: "Branch #{i}", sequence: i) }
    children = branches.map do |branch|
      Creative.insert_all!(Array.new(40) do |i|
        { user_id: @user.id, parent_id: branch.id, description: "Child #{i}", sequence: i }
      end).rows.flatten
    end
    UserCreativePreference.create!(user: @user, creative: @root, expanded_status: branches.to_h { |b| [ b.id.to_s, true ] })
    path = collavre.creatives_path(format: :json, id: @root.id)
    headers = { "X-Tree-Page" => "1" }
    get path
    full = response.parsed_body.fetch("creatives")
    assert_equal branches.map(&:id), full.pluck("id")

    get path, headers: headers
    page = response.parsed_body
    assert_equal [ branches.first.id ], page.fetch("creatives").pluck("id")
    nodes = page.dig("creatives", 0, "children_container", "nodes")
    assert_equal children.first.take(39), nodes.pluck("id")
    branch = page.dig("pagination", "branches", 0)
    assert_equal branches.first.id, branch.fetch("id")
    nodes.concat(expand(branches.first, cursor: branch.fetch("next_cursor"), tree_root_id: @root.id, level: 2))
    assert page.dig("pagination", "has_more")
    get path, params: { cursor: page.dig("pagination", "next_cursor") }, headers: headers
    assert_equal full, page.fetch("creatives") + response.parsed_body.fetch("creatives")
    refute response.parsed_body.dig("pagination", "has_more")
  end

  test "browse continuations also resume a nested branch beyond the continuation limit" do
    parent = Creative.create!(user: @user, parent: @root, description: "Parent")
    branch = Creative.create!(user: @user, parent: parent, description: "Branch")
    UserCreativePreference.create!(user: @user, creative: @root, expanded_status: { branch.id.to_s => true })
    limit = Collavre::Creatives::ChildPage::CONTINUATION_ROW_TARGET
    ids = Creative.insert_all!(Array.new(limit) do |i|
      { user_id: @user.id, parent_id: branch.id, description: "Child", sequence: i }
    end).rows.flatten

    rows = expand(parent, tree_root_id: @root.id, level: 2)
    assert_equal ids.take(limit - 1), rows.first.dig("children_container", "nodes").pluck("id")
    pending = response.parsed_body.fetch("branches").sole
    assert_equal branch.id, pending.fetch("id")
    rest = expand(branch, tree_root_id: @root.id, level: 3, cursor: pending.fetch("next_cursor"))
    assert_equal [ ids.last ], rest.pluck("id")
    refute response.parsed_body.key?("branches")
  end

  test "nested continuations keep workspace expansions and tied sibling order" do
    parent = Creative.create!(user: @user, parent: @root, description: "Parent")
    inner, later = Array.new(2) { Creative.create!(user: @user, parent: parent, description: "Inner") }
    leaf = Creative.create!(user: @user, parent: later, description: "Leaf")
    ids = Creative.insert_all!(Array.new(100) do
      { user_id: @user.id, parent_id: inner.id, description: "Child", sequence: 1 }
    end).rows.flatten.sort
    UserCreativePreference.create!(user: @user, creative: @root, expanded_status: [ parent, inner, later ].to_h { |r| [ r.id.to_s, true ] })
    get collavre.creatives_path(format: :json, id: @root.id), headers: { "X-Tree-Page" => "1" }
    page = response.parsed_body
    assert_nil page.dig("pagination", "next_cursor")
    assert page.dig("pagination", "has_more")
    branches = page.dig("pagination", "branches")
    assert_equal [ inner.id, parent.id ], branches.pluck("id")
    seen = page.dig("creatives", 0, "children_container", "nodes", 0, "children_container", "nodes").pluck("id")
    assert_equal 38, seen.size
    cursor = branches.first.fetch("next_cursor")
    2.times do
      seen.concat(expand(inner, tree_root_id: @root.id, level: 3, cursor: cursor).pluck("id"))
      cursor = response.parsed_body["next_cursor"]
    end
    assert_nil cursor
    assert_equal ids, seen
    rest = expand(parent, tree_root_id: @root.id, level: 2, cursor: branches.last.fetch("next_cursor"))
    assert_equal [ later.id ], rest.pluck("id")
    assert_equal leaf.id, rest.dig(0, "children_container", "nodes", 0, "id")
  end

  test "an expanded last slot resumes at its first child and rejects an unreadable preference root" do
    Creative.insert_all!(Array.new(39) { |i| { user_id: @user.id, parent_id: @root.id, description: "Row", sequence: i } })
    parent = Creative.create!(user: @user, parent: @root, description: "Last", sequence: 40)
    child = Creative.create!(user: @user, parent: parent, description: "Child")
    UserCreativePreference.create!(user: @user, creative: @root, expanded_status: { parent.id.to_s => true })
    get collavre.creatives_path(format: :json, id: @root.id), headers: { "X-Tree-Page" => "1" }
    assert_equal [ { "id" => parent.id, "next_cursor" => nil } ], response.parsed_body.dig("pagination", "branches")
    assert_equal [ child.id ], expand(parent, tree_root_id: @root.id).pluck("id")
    hidden = Creative.create!(user: @other, description: "Hidden")
    get collavre.children_creative_path(parent, format: :json, tree_root_id: hidden.id), headers: { "X-Tree-Page" => "1" }
    assert_response :forbidden
  end

  test "only readable active children of expanded origins count towards the first page" do
    origin = Creative.create!(user: @user, description: "Origin")
    shell = Creative.create!(user: @user, parent: @root, origin: origin, description: "Link", sequence: 0)
    sibling = Creative.create!(user: @user, parent: @root, description: "Sibling", sequence: 1)
    Creative.insert_all!(Array.new(40) do |i|
      { user_id: i.even? ? @other.id : @user.id, parent_id: origin.id, description: "Child", sequence: i,
        archived_at: i.odd? ? Time.current : nil }
    end)
    UserCreativePreference.create!(user: @user, creative: @root, expanded_status: { shell.id.to_s => true })
    path = collavre.creatives_path(format: :json, id: @root.id)
    get path, headers: { "X-Tree-Page" => "1" }
    assert_equal [ shell.id, sibling.id ], response.parsed_body.fetch("creatives").pluck("id")
    refute response.parsed_body.dig("pagination", "has_more")
    Creative.where(parent_id: origin.id).update_all(archived_at: nil, user_id: @user.id)
    get path, headers: { "X-Tree-Page" => "1" }
    assert_equal [ shell.id ], response.parsed_body.fetch("creatives").pluck("id")
    assert_equal 39, response.parsed_body.dig("creatives", 0, "children_container", "nodes").size
  end

  test "hitting the target on the last branch creates no empty follow-up page" do
    first = Creative.create!(user: @user, parent: @root, description: "First", sequence: 0)
    last = Creative.create!(user: @user, parent: @root, description: "Last", sequence: 1)
    Creative.insert_all!(Array.new(38) do |i|
      { user_id: @user.id, parent_id: last.id, description: "Child", sequence: i }
    end)
    UserCreativePreference.create!(user: @user, creative: @root, expanded_status: { last.id.to_s => true })
    get collavre.creatives_path(format: :json, id: @root.id), headers: { "X-Tree-Page" => "1" }
    assert_equal [ first.id, last.id ], response.parsed_body.fetch("creatives").pluck("id")
    assert_nil response.parsed_body.dig("pagination", "next_cursor")
    refute response.parsed_body.dig("pagination", "has_more")
  end

  test "direct tree pages reject malformed cursors" do
    get collavre.creatives_path(format: :json, id: @root.id, cursor: "invalid"), headers: { "X-Tree-Page" => "1" }
    assert_response :bad_request
  end

  test "a page skips denied children and resumes within a sequence tie" do
    hidden = Creative.create!(user: @other, parent: @root, description: "Hidden")
    children = Array.new(52) { Creative.create!(user: @user, parent: @root, description: "Visible") }
    Creative.where(parent_id: @root.id).update_all(sequence: 2)
    get collavre.children_creative_path(@root, format: :json), headers: { "X-Tree-Page" => "1" }
    assert_response :success
    page = response.parsed_body
    assert_equal children.first(50).map(&:id), page.fetch("creatives").pluck("id")
    assert_equal children.last(2).map(&:id), expand(@root, cursor: page.fetch("next_cursor")).pluck("id")
    refute response.parsed_body.key?("next_cursor")
    assert_equal 52, @root.children_with_permission(@user).size
    refute hidden.has_permission?(@user)
  end

  private

  # Reads the flag off the browse tree the same way the client does.
  def has_children?(creative, show_archived: false)
    params = { format: :json, id: @root.id }
    params[:show_archived] = true if show_archived
    get collavre.creatives_path(**params)
    assert_response :success

    node = JSON.parse(response.body).fetch("creatives").find { |n| n["id"] == creative.id }
    assert_not_nil node, "creative #{creative.id} should be rendered under the root"
    node.fetch("has_children")
  end

  # Filters find rows through the hierarchy table, which bulk inserts skip.
  def insert_children(parent, count)
    ids = Creative.insert_all!(Array.new(count) do |i|
      { user_id: @user.id, parent_id: parent.id, description: "Row", **yield(i) }
    end).rows.flatten
    ancestors = Collavre::CreativeHierarchy.where(descendant_id: parent.id).pluck(:ancestor_id, :generations)
    Collavre::CreativeHierarchy.insert_all!(ids.flat_map do |id|
      [ [ id, -1 ], *ancestors ].map { |ancestor, depth| { ancestor_id: ancestor, descendant_id: id, generations: depth + 1 } }
    end)
    ids
  end

  def filtered_rows(id:)
    params = { format: :json, id: id, min_progress: 0, max_progress: "0.99" }.compact
    get collavre.creatives_path(**params), headers: { "X-Tree-Page" => "1" }
    assert_response :success
    response.parsed_body.fetch("creatives")
  end

  # Follows the URL the server rendered, as the expansion control does.
  def open_branch(row)
    get row.dig("children_container", "load_url"), headers: { "X-Tree-Page" => "1" }, as: :json
    assert_response :success
    response.parsed_body.fetch("creatives")
  end

  # What clicking the toggle actually fetches.
  def expand(creative, **params)
    get collavre.children_creative_path(creative, format: :json, **params), headers: params[:tree_root_id] ? { "X-Tree-Page" => "1" } : {}
    assert_response :success
    JSON.parse(response.body).fetch("creatives")
  end
end
