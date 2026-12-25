require_relative "../application_system_test_case"

class CreativeDocumentViewTest < ApplicationSystemTestCase
  # Headless runners report no pointer at all, so the hover-revealed drag
  # handle needs a browser pinned to a desktop pointer to be observable.
  driven_by :hovering_pointer_headless_chrome

  setup do
    @user = User.create!(
      email: "doc-view@example.com",
      password: SystemHelpers::PASSWORD,
      name: "Doc Viewer",
      email_verified_at: Time.current,
      notifications_enabled: false
    )
    @root = Creative.create!(description: "Spec", user: @user)
    @first = Creative.create!(description: "First paragraph", user: @user, parent: @root)
    @second = Creative.create!(description: "Second paragraph", user: @user, parent: @root)

    resize_window_to
    sign_in_via_ui(@user)
  end

  def content_selector(creative)
    "creative-tree-row[creative-id='#{creative.id}'] .creative-content"
  end

  # The refresh that follows a save re-renders the row some time after the
  # editor closed; this does the same render without the wait.
  def rerender_row(creative)
    page.evaluate_async_script(<<~JS, "creative-tree-row[creative-id='#{creative.id}']")
      const row = document.querySelector(arguments[0]);
      row.requestUpdate();
      row.updateComplete.then(arguments[1]);
    JS
  end

  def tree_selector(creative)
    "creative-tree-row[creative-id='#{creative.id}'] .creative-tree"
  end

  def row_order
    page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll('#creatives creative-tree-row')).map(row => row.getAttribute('creative-id'))
    JS
  end

  def drag_select(from, to)
    page.driver.browser.action
        .move_to(find(content_selector(from)).native, -40, 0)
        .click_and_hold
        .move_to(find(content_selector(to)).native, 40, 0)
        .release
        .perform
  end

  test "clicking the document drag handle enters the creative" do
    visit collavre.creative_path(@root, view: "document")
    find(content_selector(@first)).hover
    handle = find("creative-tree-row[creative-id='#{@first.id}'] .creative-drag-handle")
    assert_equal I18n.t("collavre.dnd.document_drag_handle_hint", locale: @user.locale), handle["title"]

    handle.click

    assert_selector "creative-tree-row[creative-id='#{@first.id}'] .creative-tree-title"
    assert_selector ".creative-document-view #creatives[data-view-mode='document']"
    assert_no_selector "#inline-edit-form", visible: true
  end

  test "switching views keeps content and order, and the toggle returns to the tree" do
    visit collavre.creative_path(@root)
    assert_selector content_selector(@first)
    order = row_order

    find("#document-view-btn").click

    assert_selector ".creative-document-view #creatives[data-view-mode='document']"
    assert_selector "#document-view-btn[aria-pressed='true']"
    assert_no_selector "#creatives .creative-tree[draggable='true']"
    assert_equal order, row_order

    find("#document-view-btn").click

    assert_no_selector ".creative-document-view"
    assert_selector "#creatives .creative-tree[draggable='true']", count: 2
    assert_equal order, row_order
  end

  test "document text keeps the tree view typography" do
    @first.update!(description: "<h1>Heading one</h1>")
    @second.update!(description: "<h2>Heading two</h2><h3>Heading three</h3>")
    paragraph = Creative.create!(description: "Plain paragraph", user: @user, parent: @root)
    visit collavre.creative_path(@root)
    selectors = [ ".creative-tree-title .page-title",
      "#{content_selector(@first)} h1",
      "#{content_selector(@second)} h2",
      "#{content_selector(@second)} h3",
      content_selector(@first), content_selector(paragraph), ".creative-title-content" ]
    styles = selectors.map do |selector|
      assert_selector selector
      page.evaluate_script(<<~JS)
        (() => {
          const style = getComputedStyle(document.querySelector(#{selector.to_json}));
          return [style.fontFamily, style.fontSize, style.lineHeight, style.fontWeight, style.letterSpacing];
        })()
      JS
    end

    find("#document-view-btn").click
    assert_selector ".creative-document-view"

    selectors.zip(styles).each do |selector, style|
      actual = page.evaluate_script(<<~JS)
        (() => {
          const style = getComputedStyle(document.querySelector(#{selector.to_json}));
          return [style.fontFamily, style.fontSize, style.lineHeight, style.fontWeight, style.letterSpacing];
        })()
      JS
      assert_equal style, actual, "Typography changed for #{selector}"
    end
  end

  test "the document view stays on while moving through the tree and after a reload" do
    visit collavre.creative_path(@root)
    find("#document-view-btn").click
    assert_selector ".creative-document-view #creatives[data-view-mode='document']"

    visit collavre.creative_path(@first)
    assert_selector ".creative-document-view #document-view-btn[aria-pressed='true']"
    assert_not_includes page.current_url, "view="

    visit collavre.creatives_path
    assert_selector ".creative-document-view #creatives[data-view-mode='document']"

    page.go_back
    assert_selector ".creative-document-view #document-view-btn[aria-pressed='true']"

    find("#document-view-btn").click
    assert_no_selector ".creative-document-view"

    visit collavre.creative_path(@root)
    assert_selector "#document-view-btn[aria-pressed='false']"
    assert_no_selector ".creative-document-view"
  end

  test "a document view link opens the view and keeps it for later pages" do
    visit collavre.creative_path(@root, view: "document")
    assert_selector ".creative-document-view #creatives[data-view-mode='document']"
    assert_not_includes page.current_url, "view="

    visit collavre.creative_path(@first)
    assert_selector ".creative-document-view #document-view-btn[aria-pressed='true']"
  end

  test "dragging across rows selects text without moving, entering or editing" do
    visit collavre.creative_path(@root, view: "document")
    assert_selector content_selector(@second)
    order = row_order
    url = page.current_url

    drag_select(@first, @second)

    selected = page.evaluate_script("window.getSelection().toString()")
    assert_includes selected, "paragraph"
    assert_includes selected, "Second"
    assert_no_selector "#inline-edit-form-element", visible: true
    assert_equal url, page.current_url
    assert_equal order, row_order
  end

  test "the hover handle drags a row, and the edit button stays hidden" do
    visit collavre.creative_path(@root, view: "document")
    assert_selector content_selector(@second)
    handle = "creative-tree-row[creative-id='#{@first.id}'] .creative-drag-handle"

    assert_no_selector "#creatives .edit-inline-btn", visible: true
    find(content_selector(@first)).hover
    assert_no_selector "#creatives .edit-inline-btn", visible: true

    drag_and_drop_with_offset(find(handle), find(tree_selector(@second)), 0, 60)

    assert_selector "#creatives > creative-tree-row:nth-of-type(1) .creative-content", text: "Second paragraph"
    assert_selector "#creatives > creative-tree-row:nth-of-type(2) .creative-content", text: "First paragraph"
    # The drag action updates the DOM before the server persists the move.
    page.document.synchronize(5, errors: [ Minitest::Assertion ]) do
      assert_equal [ @second.id, @first.id ], @root.reload.children.order(:sequence).pluck(:id)
    end

    find("#document-view-btn").click
    assert_no_selector ".creative-drag-handle"
  end

  test "the title is no drop target and keeps touch dragging off" do
    visit collavre.creative_path(@root, view: "document")
    assert_selector content_selector(@second)
    order = row_order
    ids = @root.children.order(:sequence).pluck(:id)

    assert_selector ".creative-tree-title[data-dnd-disabled]"
    find(content_selector(@second)).hover
    handle = "creative-tree-row[creative-id='#{@second.id}'] .creative-drag-handle"
    drag_and_drop_with_offset(find(handle), find(".creative-tree-title"), 0, 4)

    assert_no_selector ".drag-over"
    assert_equal order, row_order
    assert_equal ids, @root.reload.children.order(:sequence).pluck(:id)
    assert_equal @root.id, @second.reload.parent_id

    find("#document-view-btn").click
    assert_no_selector ".creative-tree-title[data-dnd-disabled]"
  end

  test "the document fills the width its container gives it" do
    resize_window_to(2600, 900)
    visit collavre.creative_path(@root, view: "document")
    assert_selector content_selector(@first)

    widths = page.evaluate_script(<<~JS)
      [document.getElementById('creatives').getBoundingClientRect().width,
       document.getElementById('creatives').parentElement.getBoundingClientRect().width]
    JS
    assert_operator widths[0], :>, 760
    assert_in_delta widths[1], widths[0], 1
  end

  test "switching to the tree view while editing keeps the edited row locked" do
    visit collavre.creative_path(@root, view: "document")

    find(content_selector(@first)).click
    find("[data-lexical-editor-root][data-editor-ready='true']", wait: 5)
    find("#document-view-btn").click

    assert_selector "#{tree_selector(@second)}[draggable='true']"
    assert_selector "#{tree_selector(@first)}[draggable='false']"
    find("#inline-close", wait: 5).click
    assert_selector "#{tree_selector(@first)}[draggable='true']", wait: 10
  end

  test "closing the editor without a change leaves the row free in both views" do
    visit collavre.creative_path(@root, view: "document")

    find(content_selector(@first)).click
    find("[data-lexical-editor-root][data-editor-ready='true']", wait: 5)
    find("#inline-close", wait: 5).click
    assert_no_selector ".lexical-content-editable", visible: true, wait: 10

    # The hidden form stays in the row it last edited; a later render must not
    # read it as an open editor and lock the row.
    assert_selector "#{tree_selector(@first)} > #inline-edit-form", visible: :hidden
    rerender_row(@first)
    assert_no_selector "#{tree_selector(@first)}[draggable]"

    find("#document-view-btn").click
    assert_selector "#creatives .creative-tree[draggable='true']", count: 2
  end

  test "a click on another row closes the open editor and saves, without moving it" do
    visit collavre.creative_path(@root, view: "document")

    find(content_selector(@first)).click
    field = find(".lexical-content-editable", wait: 5)
    find("[data-lexical-editor-root][data-editor-ready='true']", wait: 5)
    field.send_keys(:end, " edited")
    find(content_selector(@second)).click

    assert_no_selector ".lexical-content-editable", visible: true, wait: 10
    assert_selector content_selector(@first), text: "First paragraph edited"
    assert_selector content_selector(@second), text: "Second paragraph"
    # The editor renders the draft before the queued save reaches the server.
    page.document.synchronize(5, errors: [ Minitest::Assertion ]) do
      assert_equal "First paragraph edited", ActionController::Base.helpers.strip_tags(@first.reload.description).strip
    end

    # The next click opens the editor on the row it lands on.
    find(content_selector(@second)).click
    assert_selector "#{tree_selector(@second)} > #inline-edit-form", visible: true, wait: 5
  end

  test "a click on the empty page outside the open editor closes it and saves" do
    visit collavre.creative_path(@root, view: "document")

    find(content_selector(@first)).click
    field = find(".lexical-content-editable", wait: 5)
    find("[data-lexical-editor-root][data-editor-ready='true']", wait: 5)
    field.send_keys(:end, " edited")

    # A click inside the editor keeps it open.
    field.click
    assert_selector "#{tree_selector(@first)} > #inline-edit-form", visible: true

    # Bring the blank space below the last row into the scrollable document pane.
    find("main").scroll_to(:bottom)
    x, y = page.evaluate_script(<<~JS)
      (() => {
        const rect = document.getElementById('creatives').getBoundingClientRect();
        return [Math.round(rect.left + rect.width / 2), Math.round(rect.bottom + 12)];
      })()
    JS
    assert_equal true, page.evaluate_script(<<~JS, x, y)
      (() => {
        const target = document.elementFromPoint(arguments[0], arguments[1]);
        const documentView = document.querySelector('.creative-document-view');
        return Boolean(target?.closest('main')) &&
          (documentView.contains(target) || target.contains(documentView)) &&
          !target.closest('creative-tree-row');
      })()
    JS
    page.driver.browser.action.move_to_location(x, y).click.perform

    assert_no_selector ".lexical-content-editable", visible: true, wait: 10
    assert_selector content_selector(@first), text: "First paragraph edited"
    page.document.synchronize(5, errors: [ Minitest::Assertion ]) do
      assert_equal "First paragraph edited", ActionController::Base.helpers.strip_tags(@first.reload.description).strip
    end
  end

  test "a link that leaves the page saves the open editor's draft first" do
    # Turbo leaves a non-HTML path alone, so this unloads the page for real.
    linked = Creative.create!(
      description: %(See <a href="/robots.txt">the robots file</a>),
      user: @user, parent: @root
    )
    visit collavre.creative_path(@root, view: "document")

    find(content_selector(@first)).click
    field = find(".lexical-content-editable", wait: 5)
    find("[data-lexical-editor-root][data-editor-ready='true']", wait: 5)
    field.send_keys(:end, " edited")
    # Well inside the autosave debounce, so only the click can have saved it.
    find("#{content_selector(linked)} a").click

    assert_current_path "/robots.txt", wait: 10
    # The link waits for the save, so it is stored by the time the page is left.
    assert_equal "First paragraph edited", ActionController::Base.helpers.strip_tags(@first.reload.description).strip
  end

  test "a link outside the document that unloads the page saves the open editor's draft first" do
    visit collavre.creative_path(@root, view: "document")

    find(content_selector(@first)).click
    field = find(".lexical-content-editable", wait: 5)
    find("[data-lexical-editor-root][data-editor-ready='true']", wait: 5)
    field.send_keys(:end, " edited")
    # A comment's link sits in the popup, outside the document view's element.
    page.execute_script(<<~JS)
      const link = document.createElement('a');
      link.id = 'outside-link';
      link.href = '/robots.txt';
      link.textContent = 'robots';
      link.style.cssText = 'position: fixed; top: 0; left: 0; z-index: 99999';
      document.body.appendChild(link);
    JS
    assert_equal false, page.evaluate_script("document.querySelector('[data-controller~=\"creatives--document-view\"]').contains(document.getElementById('outside-link'))")
    find("#outside-link").click

    assert_current_path "/robots.txt", wait: 10
    assert_equal "First paragraph edited", ActionController::Base.helpers.strip_tags(@first.reload.description).strip
  end

  test "a workspace sidebar link replaces the frame without losing the open editor's draft" do
    visit collavre.creative_path(@root, view: "document")

    find(content_selector(@first)).click
    field = find(".lexical-content-editable", wait: 5)
    find("[data-lexical-editor-root][data-editor-ready='true']", wait: 5)
    field.send_keys(:end, " edited")
    find(".creative-workspace-tree-toggle").click
    find(".creative-workspace-tree-link[data-creative-id='#{@second.id}']", wait: 10).click

    assert_current_path collavre.creatives_path(id: @second.id), wait: 10
    # The frame swap keeps the document, so the debounced save still lands.
    saved = -> { ActionController::Base.helpers.strip_tags(@first.reload.description).strip }
    Timeout.timeout(15) { sleep 0.2 until saved.call == "First paragraph edited" }
    assert_equal "First paragraph edited", saved.call
  end

  test "a link that leaves the page waits for a pending upload before the draft is saved" do
    linked = Creative.create!(
      description: %(See <a href="/robots.txt">the robots file</a>),
      user: @user, parent: @root
    )
    visit collavre.creative_path(@root, view: "document")

    find(content_selector(@first)).click
    field = find(".lexical-content-editable", wait: 5)
    find("[data-lexical-editor-root][data-editor-ready='true']", wait: 5)
    field.send_keys(:end, " edited")
    # A pending upload disables the close button, so clicking it saves nothing.
    page.execute_script("window.creativeRowEditor.setUploadsPending(true)")
    find("#{content_selector(linked)} a").click
    # An impatient second click must wait for the same save, not skip it.
    find("#{content_selector(linked)} a").click

    sleep 1
    assert_no_current_path "/robots.txt"
    assert_equal "First paragraph", ActionController::Base.helpers.strip_tags(@first.reload.description).strip

    page.execute_script("window.creativeRowEditor.resolveUploadCompletion()")
    assert_current_path "/robots.txt", wait: 10
    assert_equal "First paragraph edited", ActionController::Base.helpers.strip_tags(@first.reload.description).strip
  end

  test "a click edits in place and the change shows in the tree view" do
    visit collavre.creative_path(@root, view: "document")

    find(content_selector(@first)).click

    field = find(".lexical-content-editable", wait: 5)
    find("[data-lexical-editor-root][data-editor-ready='true']", wait: 5)
    field.send_keys(:end, " edited")
    find("#inline-close", wait: 5).click
    assert_no_selector ".lexical-content-editable", visible: true, wait: 10

    assert_selector content_selector(@first), text: "First paragraph edited"
    # Closing the editor must not turn the row back into a drag source, and the
    # hidden form it leaves in the row must not keep the row locked either.
    rerender_row(@first)
    assert_no_selector "#{tree_selector(@first)}[draggable]"
    find("#document-view-btn").click
    assert_selector "#{tree_selector(@first)}[draggable='true']"
    assert_selector content_selector(@first), text: "First paragraph edited"
    assert_equal "First paragraph edited", ActionController::Base.helpers.strip_tags(@first.reload.description).strip
  end

  # Clicks the row just left of its end controls, clear of any text.
  def click_blank(creative)
    row = "creative-tree-row[creative-id='#{creative.id}'] .creative-row"
    assert_selector row
    x, y, hit = page.evaluate_script(<<~JS)
      (() => {
        const row = document.querySelector(#{row.to_json});
        const end = row.querySelector('.creative-row-end').getBoundingClientRect();
        const x = Math.floor(end.left - 24), y = Math.floor(row.getBoundingClientRect().top + 10);
        const hit = document.elementFromPoint(x, y);
        return [x, y, row.contains(hit) && !hit.closest('a')];
      })()
    JS
    assert hit, "expected blank row space at #{x},#{y}"
    page.driver.browser.action.move_to_location(x, y).click.perform
  end

  test "a row whose title is a link is entered or edited from its blank space" do
    @first.update!(description: '<p><a href="https://example.com/">Only a link</a></p>')
    visit collavre.creative_path(@root)
    assert_selector "#{content_selector(@first)} a"
    cursor = ->(selector) { page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json})).cursor") }
    row = "creative-tree-row[creative-id='#{@first.id}'] .creative-row"
    assert_equal "pointer", cursor.call(row)

    click_blank(@first)
    assert_selector "creative-tree-row[creative-id='#{@first.id}'] .creative-tree-title"

    visit collavre.creative_path(@root, view: "document")
    assert_selector "#{content_selector(@first)} a"
    assert_equal "text", cursor.call(row)
    click_blank(@first)
    assert_selector "#{tree_selector(@first)} #inline-edit-form", visible: true
    assert_selector "creative-tree-row[creative-id='#{@root.id}'] .creative-tree-title"
  end

  test "the blank space of the title row edits it" do
    visit collavre.creative_path(@root, view: "document")
    click_blank(@root)
    assert_selector ".creative-tree-title #inline-edit-form", visible: true
  end

  test "selecting a row from its blank space in the tree view does not enter it" do
    visit collavre.creative_path(@root)
    assert_selector content_selector(@first)
    find('[aria-controls="creative-overflow-menu"]').click
    find("#select-creative-btn").click

    click_blank(@first)

    assert_selector "creative-tree-row[creative-id='#{@first.id}'] .select-creative-checkbox:checked"
    assert_selector "creative-tree-row[creative-id='#{@root.id}'] .creative-tree-title"
  end

  test "the keyboard reaches the hidden edit button and opens the editor" do
    visit collavre.creative_path(@root, view: "document")
    assert_selector content_selector(@first)
    button = "creative-tree-row[creative-id='#{@first.id}'] .edit-inline-btn"

    page.execute_script("document.querySelector(arguments[0]).focus()", button)
    assert page.evaluate_script("document.activeElement.matches(arguments[0])", button)
    # The icon-only button needs a name for screen readers, on rows and the title.
    label = I18n.t("collavre.creatives.edit_title")
    assert_selector "#{button}[aria-label='#{label}']", visible: :all
    assert_selector "creative-tree-row[is-title] .edit-inline-btn[aria-label='#{label}']", visible: :all
    page.driver.browser.action.send_keys(:enter).perform

    assert_selector "#inline-edit-form-element", visible: true
  end

  test "a click on the title edits it in place" do
    visit collavre.creative_path(@root, view: "document")
    assert_selector content_selector(@first)

    find(".creative-title-content").click

    field = find(".lexical-content-editable", wait: 5)
    find("[data-lexical-editor-root][data-editor-ready='true']", wait: 5)
    field.send_keys(:end, " edited")
    find("#inline-close", wait: 5).click
    assert_no_selector ".lexical-content-editable", visible: true, wait: 10

    assert_selector ".creative-title-content", text: "Spec edited"
    # Closing renders the optimistic title before the queued save commits.
    saved = -> { ActionController::Base.helpers.strip_tags(@root.reload.description).strip }
    Timeout.timeout(15) { sleep 0.2 until saved.call == "Spec edited" }
    assert_equal "Spec edited", saved.call
  end

  test "select mode selects rows instead of opening the editor" do
    visit collavre.creative_path(@root, view: "document")
    assert_selector content_selector(@first)
    find('[aria-controls="creative-overflow-menu"]').click
    find("#select-creative-btn").click

    find(content_selector(@first)).click
    find(content_selector(@second)).click

    assert_selector "#creatives .select-creative-checkbox:checked", count: 2
    assert_no_selector "#inline-edit-form-element", visible: true

    # The body is no drag source here, so a second click deselects the row.
    find(content_selector(@first)).click
    assert_selector "#creatives .select-creative-checkbox:checked", count: 1
    assert_no_selector "creative-tree-row[creative-id='#{@first.id}'] .creative-row.selected"

    find('[aria-controls="creative-overflow-menu"]').click
    find("#select-creative-btn").click
    find(content_selector(@first)).click

    assert_selector ".lexical-content-editable", wait: 5
  end

  test "switching views in select mode keeps the checkboxes and the selection" do
    visit collavre.creative_path(@root)
    assert_selector content_selector(@first)
    find('[aria-controls="creative-overflow-menu"]').click
    find("#select-creative-btn").click
    find("creative-tree-row[creative-id='#{@first.id}'] .select-creative-checkbox").click

    find("#document-view-btn").click

    assert_selector "#creatives[data-view-mode='document'] .select-creative-checkbox", visible: true, count: 2
    assert_selector "#creatives .select-creative-checkbox:checked", visible: true, count: 1

    find("#document-view-btn").click

    assert_selector "#creatives .select-creative-checkbox", visible: true, count: 2
    assert_selector "#creatives .select-creative-checkbox:checked", visible: true, count: 1
  end

  test "progress and the way into a creative are left out, and return with the tree" do
    visit collavre.creative_path(@root, view: "document")
    assert_selector content_selector(@first)
    progress = ":is(#creatives, .creative-tree-title) :is(.progress-toggle-wrap, .creative-progress-complete, .creative-progress-incomplete)"

    assert_no_selector progress, visible: true
    assert_no_selector ".creative-document-open"
    assert_selector "creative-tree-row[creative-id='#{@first.id}'] .comments-btn", visible: :all

    find("#document-view-btn").click

    assert_selector progress, visible: true, count: 3
  end

  test "a reader can select but not edit" do
    owner = User.create!(
      email: "doc-owner@example.com",
      password: SystemHelpers::PASSWORD,
      name: "Owner",
      email_verified_at: Time.current,
      notifications_enabled: false
    )
    shared = Creative.create!(description: "Shared spec", user: owner)
    line = Creative.create!(description: "Read only line", user: owner, parent: shared)
    CreativeShare.create!(creative: shared, user: @user, permission: :read)

    visit collavre.creative_path(shared, view: "document")
    url = page.current_url

    find(content_selector(line)).click
    find(".creative-title-content").click

    assert_no_selector "#creative-markdown-block[can-write]"
    assert_no_selector "#inline-edit-form-element", visible: true
    assert_equal url, page.current_url

    find(content_selector(line)).double_click
    assert_includes page.evaluate_script("window.getSelection().toString()"), "only"
  end

  test "a signed-out reader of a public share only gets the document, at full width" do
    CreativeShare.create!(creative: @root, user: nil, permission: :read)
    Capybara.reset_sessions!
    resize_window_to

    visit collavre.creative_path(@root, view: "tree")
    assert_selector content_selector(@first)

    assert_selector ".creative-document-view #creatives[data-view-mode='document']"
    assert_no_selector "#document-view-btn"
    assert_no_selector ".creative-drag-handle[draggable]", visible: :all
    assert_no_selector "#creatives .creative-row-end *", visible: true

    find(content_selector(@first)).hover
    assert_no_selector ".creative-drag-handle", visible: true

    @first.update!(description: "word " * 400)
    visit collavre.creative_path(@root, view: "tree")
    assert_selector content_selector(@first)
    edges = page.evaluate_script(<<~JS, content_selector(@first))
      [document.querySelector(arguments[0]).getBoundingClientRect().right,
       document.getElementById('creatives').getBoundingClientRect().right]
    JS
    assert_in_delta edges[1], edges[0], 12
  end

  test "a reader's rows have no drag handle" do
    owner = User.create!(
      email: "doc-owner2@example.com",
      password: SystemHelpers::PASSWORD,
      name: "Owner",
      email_verified_at: Time.current,
      notifications_enabled: false
    )
    shared = Creative.create!(description: "Shared spec", user: owner)
    line = Creative.create!(description: "Read only line", user: owner, parent: shared)
    CreativeShare.create!(creative: shared, user: @user, permission: :read)

    visit collavre.creative_path(shared, view: "document")
    find(content_selector(line)).hover

    assert_selector "#document-view-btn"
    assert_no_selector ".creative-drag-handle[draggable]", visible: :all
    assert_no_selector ".creative-drag-handle", visible: true
  end
  test "the title starts where the rows below it start" do
    visit collavre.creative_path(@root, view: "document")
    assert_selector content_selector(@first)
    assert_selector "html.creative-alignment-ready"

    lefts = page.evaluate_script(<<~JS, content_selector(@first))
      [document.querySelector('.creative-title-content').getBoundingClientRect().left,
       document.querySelector(arguments[0]).getBoundingClientRect().left]
    JS
    assert_in_delta lefts[1], lefts[0], 1
  end

  test "the title starts where the rows start on a touch device, which has no drag handle" do
    # Its own browser: touch emulation would otherwise outlive the test.
    using_session(:touch) do
      browser = page.driver.browser
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 420, height: 800, deviceScaleFactor: 1, mobile: true)
      browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: true)
      sign_in_via_ui(@user)
      visit collavre.creative_path(@root, view: "document")
      assert_selector content_selector(@first)
      assert_selector "html.creative-alignment-ready"
      assert page.evaluate_script("matchMedia('(pointer: coarse)').matches")
      assert_no_selector ".creative-drag-handle", visible: true

      lefts = page.evaluate_script(<<~JS, content_selector(@first))
        [document.querySelector('.creative-title-content').getBoundingClientRect().left,
         document.querySelector(arguments[0]).getBoundingClientRect().left]
      JS
      assert_in_delta lefts[1], lefts[0], 1

      selector = "creative-tree-row[creative-id='#{@first.id}'] .creative-drag-handle"
      page.execute_script("document.activeElement.blur()")
      100.times do
        page.driver.browser.action.send_keys(:tab).perform
        break if page.evaluate_script("document.activeElement.matches(arguments[0])", selector)
      end
      assert page.evaluate_script("document.activeElement.matches(arguments[0])", selector)
      assert_selector selector, visible: true
      assert_selector selector, style: { opacity: "1" }
      page.driver.browser.action.send_keys(:enter).perform
      assert_selector "creative-tree-row[creative-id='#{@first.id}'] .creative-tree-title"
    end
  end

  # Chrome's Back skips a history entry the page pushed without a user
  # activation. A swipe the browser takes over as a pan ends in pointercancel
  # and activates nothing; one the page keeps ends in pointerup, which does.
  test "a left swipe that opens a row ends in a pointerup, so Back returns to the list" do
    using_session(:touch_swipe) do
      browser = page.driver.browser
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 420, height: 800, deviceScaleFactor: 1, mobile: true)
      browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: true)
      sign_in_via_ui(@user)
      visit collavre.creative_path(@root, view: "document")
      assert_selector content_selector(@first)
      assert_selector "html.creative-alignment-ready"

      row_container = "creative-tree-row[creative-id='#{@first.id}'] > .creative-tree"
      assert_equal "pan-y pinch-zoom", find(row_container).style("touch-action").fetch("touch-action")
      assert_equal "auto", find(".creative-tree-title").style("touch-action").fetch("touch-action")

      point = page.evaluate_script(<<~JS, content_selector(@first))
        (() => {
          window.swipeEnds = [];
          for (const type of ['pointerup', 'pointercancel']) {
            addEventListener(type, () => window.swipeEnds.push(type), true);
          }
          const rect = document.querySelector(arguments[0]).getBoundingClientRect();
          return { x: 320, y: rect.y + rect.height / 2 };
        })()
      JS
      browser.execute_cdp("Input.dispatchTouchEvent", type: "touchStart", touchPoints: [ point ])
      8.times do
        point["x"] -= 20
        browser.execute_cdp("Input.dispatchTouchEvent", type: "touchMove", touchPoints: [ point ])
      end
      browser.execute_cdp("Input.dispatchTouchEvent", type: "touchEnd", touchPoints: [])

      assert_selector "creative-tree-row[creative-id='#{@first.id}'] .creative-tree-title"
      assert_equal [ "pointerup" ], page.evaluate_script("window.swipeEnds")

      page.go_back
      assert_selector content_selector(@first)
      assert_selector "creative-tree-row[creative-id='#{@root.id}'] .creative-tree-title"
    end
  end

  test "the overflow menu drops its edit toggle on a narrow screen, and the tree brings it back" do
    resize_window_to(600, 800)
    visit collavre.creative_path(@root, view: "document")
    assert_selector content_selector(@first)

    find('[aria-controls="creative-overflow-menu"]').click
    assert_selector "#export-markdown-btn"
    assert_no_selector "#toggle-edit-btn", visible: true
    assert_no_selector "#creative-overflow-menu .creative-overflow-divider.mobile-only", visible: true

    find('[aria-controls="creative-overflow-menu"]').click
    find("#document-view-btn").click
    find('[aria-controls="creative-overflow-menu"]').click
    assert_selector "#toggle-edit-btn"
  end

  def attach_svg(creative, name, width, height)
    content = %(<svg xmlns="http://www.w3.org/2000/svg" width="#{width}" height="#{height}"><rect width="#{width}" height="#{height}" fill="teal"/></svg>)
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(content), filename: name, content_type: "image/svg+xml",
      metadata: { "width" => width, "height" => height, "analyzed" => true })
    creative.files.attach(blob)
    Rails.application.routes.url_helpers.rails_blob_path(blob, only_path: true)
  end

  def image_size(name)
    image = find("img[src*='#{name}']")
    page.evaluate_async_script(<<~JS, image)
      const image = arguments[0], done = arguments[arguments.length - 1];
      const report = () => { const box = image.getBoundingClientRect(); done([box.width, box.height]); };
      if (image.complete && image.naturalWidth) report();
      else image.addEventListener("load", report, { once: true });
    JS
  end

  test "wide images fit the document column up to 800px unless explicitly sized" do
    resize_window_to(2600, 900)
    wide = attach_svg(@first, "wide.svg", 2400, 600)
    resized = attach_svg(@first, "resized.svg", 2400, 600)
    @first.update!(description: <<~HTML)
      <img src="#{wide}" alt="Wide">
      <img src="#{resized}" alt="Resized" width="900">
    HTML

    visit collavre.creative_path(@root, view: "document")
    width, height = image_size("wide.svg")
    assert_in_delta 800, width, 1
    assert_in_delta 200, height, 1
    assert_in_delta 900, image_size("resized.svg")[0], 1

    resize_window_to(720, 900)
    image = find("img[alt=Wide]")
    column = page.evaluate_script("arguments[0].parentElement.clientWidth", image)
    assert_operator column, :<, 800
    assert_in_delta column, image_size("wide.svg")[0], 1
  end

  test "slide images and backgrounds retain their layout in document view" do
    src = attach_svg(@first, "slide.svg", 1280, 960)
    @first.update!(description: <<~HTML)
      <div class="ppt-slide ppt-slide--precise ppt-slide--wide">
        <div class="ppt-slide-background ppt-slide-image"><img src="#{src}" alt=""></div>
        <div class="ppt-slide-element ppt-slide-image"><img src="#{src}" alt="Picture"></div>
      </div>
    HTML

    visit collavre.creative_path(@root, view: "document")
    all(".ppt-slide-image img", count: 2, visible: :all).each do |image|
      assert_equal "none", image.style("max-height")["max-height"]
      assert_equal "fill", image.style("object-fit")["object-fit"]
    end
  end

  test "unsized images are capped to read with the text, sized ones keep their width, and a click enlarges" do
    auto = attach_svg(@first, "auto.svg", 1280, 8908)
    tall = attach_svg(@first, "tall.svg", 1000, 3000)
    sized = attach_svg(@first, "sized.svg", 1000, 3000)
    @first.update!(description: <<~HTML)
      <p>Shots</p>
      <img src="#{auto}" alt="Auto">
      <img src="#{tall}" alt="Tall" width="inherit">
      <img src="#{sized}" alt="Sized" width="120">
    HTML

    visit collavre.creative_path(@root)
    assert_selector "img[alt=Auto][width='1280'][height='8908']"
    assert_operator image_size("auto.svg")[1], :>, 520
    assert_operator image_size("tall.svg")[1], :>, 520

    visit collavre.creative_path(@root, view: "document")
    width, height = image_size("tall.svg")
    assert_in_delta [ page.evaluate_script("window.innerHeight") * 0.6, 520 ].min, height, 1
    auto_width, auto_height = image_size("auto.svg")
    assert_in_delta height, auto_height, 1
    assert_in_delta height * 1280 / 8908, auto_width, 1
    assert_in_delta height / 3.0, width, 1
    assert_in_delta 120, image_size("sized.svg")[0], 1

    find("img[alt='Auto']").click
    assert_selector ".image-lightbox-dialog[open] .image-lightbox-image[alt='Auto']"
    assert_no_selector ".lexical-content-editable", visible: true
  end
end
