require_relative "../application_system_test_case"

class DragDropSystemTest < ApplicationSystemTestCase
  setup do
    @user = User.create!(
      email: "drag-user@example.com",
      password: SystemHelpers::PASSWORD,
      name: "DragUser",
      email_verified_at: Time.current,
      notifications_enabled: false,
    )
    @root = Creative.create!(description: "Root", user: @user)
    @child_a = Creative.create!(description: "Task A", user: @user, parent: @root, sequence: 0)
    @child_b = Creative.create!(description: "Task B", user: @user, parent: @root, sequence: 1)

    resize_window_to
    sign_in_via_ui(@user)
  end

  test "user can reorder creatives with drag and drop" do
    visit collavre.creative_path(@root)

    assert_selector "#creative-#{@child_a.id}", wait: 5
    assert_selector "#creative-#{@child_b.id}", wait: 5

    source = find("#creative-#{@child_a.id}")
    target = find("#creative-#{@child_b.id}")

    drag_and_drop_with_offset(source, target, 0, 60)

    assert_selector "#creatives > creative-tree-row:nth-of-type(1) .creative-row", text: "Task B", wait: 5
    assert_selector "#creatives > creative-tree-row:nth-of-type(2) .creative-row", text: "Task A", wait: 5

    order = @root.reload.children.order(:sequence).map { |c| ActionController::Base.helpers.strip_tags(c.description) }
    assert_equal [ "Task B", "Task A" ], order
  end

  # The drop is rendered in place, so the tree must not be refetched afterwards:
  # a refetch replaces every row, and a marker left on one would not survive it.
  test "reordering keeps the rendered rows instead of reloading the tree" do
    visit collavre.creative_path(@root)

    assert_selector "#creative-#{@child_a.id}", wait: 5
    assert_selector "#creative-#{@child_b.id}", wait: 5
    page.execute_script("document.querySelectorAll('#creatives creative-tree-row').forEach((row) => { row.dataset.keptAcrossDrop = 'true' })")

    drag_and_drop_with_offset(find("#creative-#{@child_a.id}"), find("#creative-#{@child_b.id}"), 0, 60)

    assert_selector "#creatives > creative-tree-row:nth-of-type(2) .creative-row", text: "Task A", wait: 5
    # Longer than the move request, the reload debounce and the refetch it would start.
    sleep 1
    assert_equal @child_b, @root.reload.children.order(:sequence).first

    assert_selector "#creatives creative-tree-row[data-kept-across-drop='true']", count: 2
  end

  # No refetch follows an in-place drop, and the user who dropped is left out of
  # the broadcast, so the progress the new parent rolls up has to arrive with it.
  test "nesting a row updates its new parent's progress without reloading the tree" do
    @child_a.update!(progress: 1.0)
    visit collavre.creative_path(@root)

    assert_selector "#creative-#{@child_a.id}", wait: 5
    assert_selector "#creative-#{@child_b.id}", wait: 5
    page.execute_script("document.querySelectorAll('#creatives creative-tree-row').forEach((row) => { row.dataset.keptAcrossDrop = 'true' })")

    drag_and_drop_with_offset(find("#creative-#{@child_a.id}"), find("#creative-#{@child_b.id}"), 0, 0)

    assert_selector "creative-tree-row[creative-id='#{@child_b.id}'][data-progress-value='1']", wait: 5
    assert_equal @child_b, @child_a.reload.parent
    assert_selector "#creatives creative-tree-row[data-kept-across-drop='true']", count: 2
  end

  # A collapsed branch has none of its children on screen, so a row dropped into
  # it is read from the server together with them - and nothing else is.
  test "nesting a row into a collapsed branch reads that branch without reloading the tree" do
    nested = Creative.create!(description: "Task B1", user: @user, parent: @child_b, sequence: 0)
    child_c = Creative.create!(description: "Task C", user: @user, parent: @root, sequence: 2)
    visit collavre.creative_path(@root)

    assert_selector "#creative-#{@child_a.id}", wait: 5
    assert_selector "#creative-#{child_c.id}", wait: 5
    assert_no_selector "#creative-#{nested.id}"
    mark_rendered_rows

    drag_and_drop_with_offset(find("#creative-#{@child_a.id}"), find("#creative-#{@child_b.id}"), 0, 0)

    assert_selector "#creative-children-#{@child_b.id} > creative-tree-row", count: 2, wait: 5
    assert_selector "#creative-children-#{@child_b.id} #creative-#{nested.id}"
    assert_selector "#creative-children-#{@child_b.id} #creative-#{@child_a.id}"
    sleep 1
    assert_equal [ nested, @child_a ], @child_b.reload.children.order(:sequence).to_a
    assert_selector "#creatives > creative-tree-row[data-kept-across-drop='true']", count: 2
  end

  # The branch is redrawn from the server, which knows nothing of what the user
  # opened on screen: a row dropped while open has to still be open afterwards.
  test "nesting an open row into a collapsed branch keeps it open" do
    Creative.create!(description: "Task B1", user: @user, parent: @child_b, sequence: 0)
    grandchild = Creative.create!(description: "Task A1", user: @user, parent: @child_a, sequence: 0)
    visit collavre.creative_path(@root)

    assert_selector "#creative-#{@child_a.id}", wait: 5
    find("#creative-#{@child_a.id} .creative-toggle-btn").click
    assert_selector "#creative-#{grandchild.id}", wait: 5

    drag_and_drop_with_offset(find("#creative-#{@child_a.id}"), find("#creative-#{@child_b.id}"), 0, 0)

    assert_selector "#creative-children-#{@child_b.id} > creative-tree-row", count: 2, wait: 5
    assert_selector "#creative-children-#{@child_b.id} creative-tree-row[creative-id='#{@child_a.id}'][expanded]", wait: 5
    assert_selector "#creative-children-#{@child_b.id} #creative-#{grandchild.id}", wait: 5
    assert_equal @child_b, @child_a.reload.parent
  end

  # A multi-row drag is not moved as it is dropped; the rows are moved once the
  # server has the new order, and they are the same rows.
  test "dragging several selected rows keeps the rendered rows instead of reloading the tree" do
    child_c = Creative.create!(description: "Task C", user: @user, parent: @root, sequence: 2)
    visit collavre.creative_path(@root)

    assert_selector "#creative-#{child_c.id}", wait: 5
    page.execute_script("document.getElementById('select-creative-btn').click()")
    assert_selector ".select-creative-checkbox", wait: 5, visible: :all
    page.execute_script(<<~JS, [ @child_a.id, @child_b.id ])
      arguments[0].forEach((id) => document.querySelector(`#creative-${id} .select-creative-checkbox`).click())
    JS
    mark_rendered_rows

    drag_and_drop_with_offset(find("#creative-#{@child_a.id}"), find("#creative-#{child_c.id}"), 0, 60)

    assert_selector "#creatives > creative-tree-row:nth-of-type(1) .creative-row", text: "Task C", wait: 5
    assert_selector "#creatives > creative-tree-row:nth-of-type(2) .creative-row", text: "Task A"
    assert_selector "#creatives > creative-tree-row:nth-of-type(3) .creative-row", text: "Task B"
    sleep 1
    assert_equal [ child_c, @child_a, @child_b ], @root.reload.children.order(:sequence).to_a
    assert_selector "#creatives creative-tree-row[data-kept-across-drop='true']", count: 3
  end

  private

  def mark_rendered_rows
    page.execute_script("document.querySelectorAll('#creatives creative-tree-row').forEach((row) => { row.dataset.keptAcrossDrop = 'true' })")
  end
end
