/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'

const fakeTurbo = { StreamActions: {} }

jest.unstable_mockModule('@hotwired/turbo-rails', () => ({ Turbo: fakeTurbo }))
jest.unstable_mockModule('../../creatives/tree_renderer', () => ({
  createRow: jest.fn(),
  dispatchCreativeTreeUpdated: jest.fn(), renderCreativeTree: jest.fn(),
  applyRowProperties: jest.fn(),
  replaceProgressControl: jest.fn((_html, controlHtml) => controlHtml),
  syncProgressHtmlFromDom: jest.fn(),
  updateProgressHtml: jest.fn((html, progress) => progress === 1
    ? html.replace('class="progress-toggle-checkbox"', 'class="progress-toggle-checkbox" checked="checked"')
      .replace('data-current-progress="0"', 'data-current-progress="1"')
      .replace('data-new-progress="1"', 'data-new-progress="0"')
      .replace('title="Mark complete"', 'title="Mark incomplete"')
    : html),
}))

await import('../turbo_stream_actions')
const { createRow, syncProgressHtmlFromDom } = await import('../../creatives/tree_renderer')
const { updateProgressForRow } = await import('../turbo_stream_actions')

const EMPTY_HTML = '<div data-creatives-empty-state=""><p>No sub-creatives found.</p></div>'

// Mirrors creatives/index.html.erb: title row above the tree container with the
// server-rendered placeholder inside it.
function renderEmptyTreeForParent(parentId) {
  document.body.innerHTML = `
    <creative-tree-row is-title creative-id="${parentId}"></creative-tree-row>
    <div id="creatives" data-loaded="true">${EMPTY_HTML}</div>
  `
  createRow.mockImplementation((creative) => {
    const row = document.createElement('creative-tree-row')
    row.setAttribute('creative-id', String(creative.id))
    row.setAttribute('parent-id', String(creative.parent_id))
    return row
  })
  return document.getElementById('creatives')
}

function dispatchCreativeTreeStream(payload) {
  fakeTurbo.StreamActions.refresh_creative_tree.call({
    getAttribute: (name) => name === 'data' ? JSON.stringify(payload) : null,
  })
}

test('generic tree invalidation refreshes both tree implementations', () => {
  const legacyRefresh = jest.fn()
  const workspaceRefresh = jest.fn()
  document.addEventListener('creative-sync:refetch', legacyRefresh, { once: true })
  document.addEventListener('workspace-tree:invalidate', workspaceRefresh, { once: true })

  fakeTurbo.StreamActions.invalidate_creative_tree.call({})

  expect(legacyRefresh).toHaveBeenCalled()
  expect(workspaceRefresh).toHaveBeenCalled()
})

afterEach(() => {
  document.body.innerHTML = ''
  jest.restoreAllMocks()
})

test('remote destroyed streams notify chat even when no tree row is visible', () => {
  const destroyedEvents = []
  const invalidatedEvents = []
  document.addEventListener('creative-destroyed', (event) => destroyedEvents.push(event.detail), { once: true })
  document.addEventListener('workspace-tree:invalidate', (event) => invalidatedEvents.push(event), { once: true })

  dispatchCreativeTreeStream({
    action: 'destroyed',
    creative: { id: 123, linked_id: 456, parent_id: 42 },
  })

  expect(destroyedEvents).toEqual([{ creativeIds: ['456', '123'] }])
  expect(invalidatedEvents).toHaveLength(1)
})

test('remote destroyed streams deduplicate identical effective and origin IDs', () => {
  const listener = jest.fn()
  document.addEventListener('creative-destroyed', listener, { once: true })

  dispatchCreativeTreeStream({
    action: 'destroyed',
    creative: { id: 123 },
  })

  expect(listener).toHaveBeenCalledWith(expect.objectContaining({
    detail: { creativeIds: ['123'] },
  }))
})

function dispatchAttachment(id, parentId, sequence) {
  dispatchCreativeTreeStream({
    action: 'created',
    creative: { id, parent_id: parentId, sequence, inline_editor_payload: { creative_type: 'attachment' } },
  })
}

test.each(['tree', 'existing row'])('attachments inherit editor icons from the %s', source => {
  const tree = renderEmptyTreeForParent(42)
  const icons = source === 'tree' ? tree : document.querySelector('creative-tree-row[is-title]')
  icons.dataset.editIconHtml = '<svg>edit</svg>'
  icons.dataset.editOffIconHtml = '<svg>off</svg>'

  dispatchAttachment(7, 42, 1)

  const row = tree.querySelector('creative-tree-row[creative-id="7"]')
  expect(row.editIconHtml).toBe(icons.dataset.editIconHtml)
  expect(row.editOffIconHtml).toBe(icons.dataset.editOffIconHtml)
})

test('attachments keep icons already rendered from the broadcast', () => {
  const tree = renderEmptyTreeForParent(42)
  tree.dataset.editIconHtml = '<svg>default</svg>'
  const row = document.createElement('creative-tree-row')
  row.editIconHtml = '<svg>custom</svg>'
  createRow.mockReturnValueOnce(row)

  dispatchAttachment(7, 42, 1)

  expect(row.editIconHtml).toBe('<svg>custom</svg>')
})

test('attachments insert once without reloading existing rows', () => {
  const tree = renderEmptyTreeForParent(42)
  tree.insertAdjacentHTML('beforeend', '<creative-tree-row creative-id="5" sequence="0"></creative-tree-row>')
  const sibling = tree.lastElementChild
  const refetch = jest.fn()
  const workspace = jest.fn()
  document.addEventListener('creative-sync:refetch', refetch)
  document.addEventListener('workspace-tree:invalidate', workspace)
  try {
    dispatchAttachment(7, 42, 1)
    dispatchAttachment(8, 42, 2)
    dispatchAttachment(7, 42, 1)
    expect([...tree.querySelectorAll('creative-tree-row')].map(row => row.getAttribute('creative-id'))).toEqual(['5', '7', '8'])
    expect(sibling.isConnected).toBe(true)
    expect(refetch).not.toHaveBeenCalled()
    expect(workspace).toHaveBeenCalledWith(expect.objectContaining({ detail: expect.objectContaining({ attachmentCreated: true }) }))
  } finally {
    document.removeEventListener('creative-sync:refetch', refetch)
    document.removeEventListener('workspace-tree:invalidate', workspace)
  }
})

test('attachments leave unloaded branches closed until expanded', () => {
  const tree = renderEmptyTreeForParent(42)
  tree.innerHTML = '<creative-tree-row creative-id="5"></creative-tree-row><div id="creative-children-5" data-loaded="false"></div>'
  dispatchAttachment(7, 5, 1)
  expect(tree.firstElementChild.hasAttribute('expanded')).toBe(false)
  expect(tree.lastElementChild.childElementCount).toBe(0)
})

test('attachments update only the loaded branch without expanding it', () => {
  const tree = renderEmptyTreeForParent(42)
  tree.innerHTML = '<creative-tree-row creative-id="5"></creative-tree-row><div id="creative-children-5" data-loaded="true" data-expanded="false" style="display:none"></div>'
  const branch = tree.lastElementChild
  dispatchAttachment(7, 5, 1)
  expect(branch.querySelector('[creative-id="7"]')).not.toBeNull()
  expect(branch.dataset.expanded).toBe('false')
  expect(branch.style.display).toBe('none')
  expect(tree.firstElementChild.hasAttribute('expanded')).toBe(false)
})

test('attachments restore the toggle of a branch emptied by a move', () => {
  const tree = renderEmptyTreeForParent(42)
  tree.innerHTML = '<creative-tree-row creative-id="5"></creative-tree-row><div id="creative-children-5" data-loaded="true" data-expanded="false" style="display:none"></div>'
  const parent = tree.firstElementChild
  parent.hasChildren = false
  dispatchAttachment(7, 5, 1)
  expect(parent.hasChildren).toBe(true)
  expect(parent.hasAttribute('has-children')).toBe(true)
  expect(parent.hasAttribute('expanded')).toBe(false)
})

test('attachments arriving while the list is loading request the persisted list', () => {
  const tree = renderEmptyTreeForParent(42)
  delete tree.dataset.loaded
  const refetch = jest.fn()
  document.addEventListener('creative-sync:refetch', refetch, { once: true })
  dispatchAttachment(7, 42, 1)
  expect(refetch).toHaveBeenCalledTimes(1)
})

test('filtered lists recheck attachment membership', () => {
  const tree = renderEmptyTreeForParent(42)
  tree.setAttribute('data-creatives--tree-url-value', '/creatives?search=invoice')
  const refetch = jest.fn()
  document.addEventListener('creative-sync:refetch', refetch, { once: true })
  dispatchAttachment(7, 42, 1)
  expect(refetch).toHaveBeenCalledTimes(1)
})

test('remote creates with stale sibling positions request the persisted list order', () => {
  const container = renderEmptyTreeForParent(42)
  container.insertAdjacentHTML('beforeend', '<creative-tree-row creative-id="5" parent-id="42" sequence="0"></creative-tree-row>')
  const refetch = jest.fn()
  document.addEventListener('creative-sync:refetch', refetch)

  try {
    // The second insert after 5 moved 7 to sequence 2 in the database.
    // Its earlier broadcast still says sequence 1 and can arrive last.
    for (const id of [8, 7]) {
      dispatchCreativeTreeStream({
        action: 'created',
        creative: { id, parent_id: 42, sequence: 1, after_id: 5, previous_sibling_id: 5 },
      })
    }

    expect(refetch).toHaveBeenCalledTimes(2)
  } finally {
    document.removeEventListener('creative-sync:refetch', refetch)
  }
})

test.each([
  ['/creatives?comment=true', 0],
  ['/creatives?comment=true&search_mode=tree', 1],
])('remote create preserves in-place insertion for %s', (url, reloadCount) => {
  const container = renderEmptyTreeForParent(42)
  container.setAttribute('data-creatives--tree-url-value', url)
  container.insertAdjacentHTML('beforeend', '<creative-tree-row creative-id="5" parent-id="42" sequence="0"></creative-tree-row>')
  const refetch = jest.fn()
  document.addEventListener('creative-sync:refetch', refetch)

  try {
    dispatchCreativeTreeStream({
      action: 'created',
      creative: { id: 7, parent_id: 42, sequence: 1, previous_sibling_id: 5 },
    })

    expect(container.querySelector('creative-tree-row[creative-id="7"]')).not.toBeNull()
    expect(refetch).toHaveBeenCalledTimes(reloadCount)
  } finally {
    document.removeEventListener('creative-sync:refetch', refetch)
  }
})

test('remote created streams clear the empty-state placeholder', () => {
  const container = renderEmptyTreeForParent(42)

  dispatchCreativeTreeStream({
    action: 'created',
    creative: { id: 7, parent_id: 42, level: 2, sequence: 0 },
  })

  expect(container.querySelector('creative-tree-row[creative-id="7"]')).not.toBeNull()
  expect(container.querySelector('[data-creatives-empty-state]').hidden).toBe(true)
})

test('remote destroyed streams restore the empty-state placeholder for the last row', () => {
  const container = renderEmptyTreeForParent(42)
  dispatchCreativeTreeStream({
    action: 'created',
    creative: { id: 7, parent_id: 42, level: 2, sequence: 0 },
  })

  dispatchCreativeTreeStream({
    action: 'destroyed',
    creative: { id: 7, parent_id: 42 },
  })

  expect(container.querySelector('creative-tree-row')).toBeNull()
  expect(container.querySelector('[data-creatives-empty-state]').hidden).toBe(false)
})

test('remote destroyed streams keep the placeholder hidden while rows remain', () => {
  const container = renderEmptyTreeForParent(42)
  dispatchCreativeTreeStream({
    action: 'created',
    creative: { id: 7, parent_id: 42, level: 2, sequence: 0 },
  })
  dispatchCreativeTreeStream({
    action: 'created',
    creative: { id: 8, parent_id: 42, level: 2, sequence: 1 },
  })

  dispatchCreativeTreeStream({
    action: 'destroyed',
    creative: { id: 7, parent_id: 42 },
  })

  expect(container.querySelector('creative-tree-row[creative-id="8"]')).not.toBeNull()
  expect(container.querySelector('[data-creatives-empty-state]').hidden).toBe(true)
})

test('remote progress updates keep checkbox controls actionable', () => {
  const row = {
    dataset: {},
    progressHtml: '<span class="progress-toggle-wrap" data-progress-toggle="true" data-current-progress="0" data-new-progress="1" data-mark-complete="Mark complete" data-mark-incomplete="Mark incomplete" title="Mark complete"><input type="checkbox" class="progress-toggle-checkbox"></span>',
  }

  updateProgressForRow(row, 1, '100%')

  expect(syncProgressHtmlFromDom).toHaveBeenCalledWith(row)
  expect(row.progressHtml).toContain('checked="checked"')
  expect(row.progressHtml).toContain('data-current-progress="1"')
  expect(row.progressHtml).toContain('data-new-progress="0"')
  expect(row.progressHtml).toContain('title="Mark incomplete"')
})

test('remote child creation changes the parent checkbox into its rollup control', () => {
  document.body.innerHTML = '<div id="creatives"><creative-tree-row creative-id="42"></creative-tree-row></div>'
  const parent = document.querySelector('creative-tree-row[creative-id="42"]')
  parent.progressHtml = '<span data-progress-toggle="true"><input class="progress-toggle-checkbox"></span>'
  parent.dataset.progressHtml = parent.progressHtml

  dispatchCreativeTreeStream({
    action: 'created',
    creative: {
      id: 7,
      parent_id: 42,
      level: 2,
      sequence: 0,
      ancestors: [{ id: 42, progress: 0.5, progress_html: '<span class="creative-progress-incomplete">50%</span>' }],
    },
  })

  expect(parent.hasChildren).toBe(true)
  expect(parent.progressHtml).toBe('<span class="creative-progress-incomplete">50%</span>')
})

test('remote child deletion restores the parent leaf checkbox control', () => {
  document.body.innerHTML = `
    <div id="creatives">
      <creative-tree-row creative-id="42" has-children></creative-tree-row>
      <div id="creative-children-42"><creative-tree-row creative-id="7"></creative-tree-row></div>
    </div>
  `
  const parent = document.querySelector('creative-tree-row[creative-id="42"]')
  parent.hasChildren = true
  parent.progressHtml = '<span class="creative-progress-incomplete">0%</span>'
  parent.dataset.progressHtml = parent.progressHtml
  const checkbox = '<span data-progress-toggle="true"><input class="progress-toggle-checkbox"></span>'

  dispatchCreativeTreeStream({
    action: 'destroyed',
    creative: {
      id: 7,
      parent_id: 42,
      ancestors: [{ id: 42, progress: 0, progress_html: checkbox }],
    },
  })

  expect(parent.hasChildren).toBe(false)
  expect(parent.progressHtml).toBe(checkbox)
})

test('an older update broadcast cannot replace a queued local row after the editor moves away', async () => {
  const { applyRowProperties } = await import('../../creatives/tree_renderer')
  applyRowProperties.mockClear()
  document.body.innerHTML = '<form id="inline-edit-form-element" data-creative-id="43"></form><creative-tree-row creative-id="42"><div class="creative-tree" data-save-state="pending"></div></creative-tree-row>'
  const payload = { action: 'updated', creative: { id: 42, description: 'old server body', inline_editor_payload: { description: 'old server body' } } }
  dispatchCreativeTreeStream(payload)
  expect(applyRowProperties).not.toHaveBeenCalled()
  // The save's completion reads this to refetch the row the broadcast described.
  expect(document.querySelector('creative-tree-row').dataset.missedSync).toBe('true')
  delete document.querySelector('.creative-tree').dataset.saveState
  dispatchCreativeTreeStream(payload)
  expect(applyRowProperties).toHaveBeenCalledTimes(1)
})

test('creative tree streams announce the synced creative for the slide chat', () => {
  const synced = []
  document.addEventListener('collavre:creative-synced', (event) => synced.push(event.detail), { once: true })

  dispatchCreativeTreeStream({ action: 'destroyed', creative: { id: 7, parent_id: 3 } })

  expect(synced).toEqual([{ action: 'destroyed', creative: { id: 7, parent_id: 3 } }])
})

test('passes workspace content to the sidebar even without a center row', () => {
  const listener = jest.fn()
  document.addEventListener('workspace-tree:invalidate', listener, { once: true })
  const content = { content_id: 7, label: 'New label' }
  dispatchCreativeTreeStream({ action: 'updated', creative: { id: 7, workspace_content: content } })
  expect(listener.mock.calls[0][0].detail.content).toEqual(content)
})

test('subtree completion removes linked placements without invalidating the tree', async () => {
  document.body.innerHTML = '<div id="creatives"><creative-tree-row creative-id="3"></creative-tree-row><creative-tree-row creative-id="4"></creative-tree-row></div>'
  const invalidate = jest.fn()
  const destroyed = jest.fn()
  document.addEventListener('workspace-tree:invalidate', invalidate)
  document.addEventListener('creative-destroyed', destroyed, { once: true })
  await fakeTurbo.StreamActions.creative_subtree_result.call({
    getAttribute: () => JSON.stringify({ id: 1, ids: [1, 2, 3] }),
  })
  document.removeEventListener('workspace-tree:invalidate', invalidate)
  expect(destroyed.mock.calls[0][0].detail).toEqual({ creativeIds: ['1', '2', '3'], completeIds: true, removesSubtree: true })
  expect(document.querySelector('[creative-id="3"]')).toBeNull()
  expect(document.querySelector('[creative-id="4"]')).toBeTruthy()
  expect(invalidate).not.toHaveBeenCalled()
})

test('a rejected job clears the pending root and requests recovery', async () => {
  document.body.innerHTML = '<div id="creatives" data-pending-subtree-id="1"></div>'
  const invalidate = jest.fn()
  document.addEventListener('workspace-tree:invalidate', invalidate, { once: true })
  await fakeTurbo.StreamActions.creative_subtree_result.call({
    getAttribute: () => JSON.stringify({ id: 1, ids: [] }),
  })
  expect(document.querySelector('[data-pending-subtree-id]')).toBeNull()
  expect(invalidate.mock.calls[0][0].detail.failedSubtreeId).toBe('1')
})

test('completion updates the parent progress and removes the final child toggle', async () => {
  document.body.innerHTML = '<creative-tree-row creative-id="5" has-children></creative-tree-row><div class="creative-children" id="creative-children-5"><creative-tree-row creative-id="6"></creative-tree-row></div>'
  await fakeTurbo.StreamActions.creative_subtree_result.call({
    getAttribute: () => JSON.stringify({ id: 6, ids: [6], job_id: 'ok', ancestors: [{ id: 5, progress: 0.5 }] }),
  })
  const row = document.querySelector('[creative-id="5"]')
  expect(row.hasAttribute('has-children')).toBe(false)
  expect(row.dataset.progressValue).toBe('0.5')
})

test('a stream connection recovers a failure it missed', async () => {
  document.body.innerHTML = '<div id="creatives" data-pending-subtree-id="9" data-pending-subtree-job="offline"></div>'
  const previous = global.fetch
  global.fetch = jest.fn().mockResolvedValue({
    ok: true, status: 200, headers: new Headers(), json: async () => ({ id: 9, ids: [], job_id: 'offline' }),
  })
  const recovered = new Promise(resolve => {
    document.addEventListener('workspace-tree:invalidate', resolve, { once: true })
  })
  document.dispatchEvent(new CustomEvent('creative-tree-stream:connected'))
  expect((await recovered).detail.failedSubtreeId).toBe('9')
  expect(document.querySelector('[data-pending-subtree-id]')).toBeNull()
  global.fetch = previous
})

test('a delete acknowledged after the stream reconnected asks for the outcome it missed', async () => {
  const { acknowledgeDelete, visibleNodes } = await import('../subtree_deletion')
  const previous = global.fetch
  global.fetch = jest.fn(async () => ({ status: 200, ok: true, headers: new Headers(), json: async () => ({ id: 12, ids: [], job_id: 'late-ack' }) }))
  document.body.innerHTML = '<div id="creatives"></div>'
  const tree = document.getElementById('creatives')
  document.dispatchEvent(new CustomEvent('creative-tree-stream:connected'))
  expect(global.fetch).not.toHaveBeenCalled()

  acknowledgeDelete(12, 'late-ack')
  expect(visibleNodes(tree, [{ id: 12 }])).toEqual([])
  await new Promise(resolve => setTimeout(resolve, 0))
  expect(global.fetch.mock.calls[0][0]).toContain('/creatives/subtree_deletions/late-ack')
  expect(visibleNodes(tree, [{ id: 12 }])).toHaveLength(1)
  global.fetch = previous
})
