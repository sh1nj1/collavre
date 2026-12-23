/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import ExpansionController from '../../controllers/creatives/expansion_controller'
import { expandBranchWithChildren } from '../branch_expansion'
import { latestBranchRead, readBranch } from '../branch_reads'
import { reloadBranch } from '../drag_drop/operations'

const turbo = { StreamActions: {} }
jest.unstable_mockModule('@hotwired/turbo-rails', () => ({ Turbo: turbo }))
await import('../../lib/turbo_stream_actions')

const flush = () => new Promise((resolve) => setTimeout(resolve, 0))
const node = (id) => ({ id, dom_id: `creative-${id}`, level: 2, description: `row ${id}` })
const answer = (ids) => ({ ok: true, headers: new Headers(), json: async () => ({ creatives: ids.map(node) }) })
const drawnIds = (container) => Array.from(container.querySelectorAll('creative-tree-row'), (row) => row.getAttribute('creative-id'))

describe('reads of one branch', () => {
  let row
  let container
  let pending
  let controller

  beforeEach(() => {
    document.body.innerHTML = '<section><creative-tree-row creative-id="1" has-children></creative-tree-row><div id="creative-children-1" data-loaded="false" data-load-url="/creatives/1/children"></div></section>'
    row = document.querySelector('creative-tree-row')
    container = document.getElementById('creative-children-1')
    pending = []
    global.fetch = jest.fn(() => new Promise((resolve, reject) => { pending.push({ resolve, reject }) }))
    controller = Object.create(ExpansionController.prototype)
    jest.spyOn(console, 'error').mockImplementation(() => {})
  })

  afterEach(() => {
    console.error.mockRestore()
  })

  test.each(['click', 'hover'])('attachments during %s expansion refresh only the pending branch once', async (mode) => {
    container.parentElement.id = 'creatives'
    container.parentElement.dataset.loaded = 'true'
    const opening = mode === 'click' ? controller.ensureLoaded(row, container) : expandBranchWithChildren(row, container)
    for (const id of [3, 4]) {
      const creative = { id, parent_id: 1, inline_editor_payload: { creative_type: 'attachment' } }
      turbo.StreamActions.refresh_creative_tree.call({ getAttribute: () => JSON.stringify({ action: 'created', creative }) })
    }
    pending[0].resolve(answer([2]))
    await flush()
    expect(drawnIds(container)).toEqual([])
    expect(fetch.mock.calls.map(([url]) => url)).toEqual(Array(2).fill('/creatives/1/children'))
    pending[1].resolve(answer([2, 3, 4]))
    await expect(opening).resolves.toBe(true)
    expect(drawnIds(container)).toEqual(['2', '3', '4'])
    expect(container.dataset.loaded).toBe('true')
  })

  test('an attachment during a move reload of a drawn branch repeats that read', async () => {
    container.parentElement.id = 'creatives'
    container.parentElement.dataset.loaded = 'true'
    container.innerHTML = '<creative-tree-row creative-id="2"></creative-tree-row>'
    const reloading = reloadBranch(row)
    expect(container.dataset.loaded).toBe('true')
    const creative = { id: 3, parent_id: 1, inline_editor_payload: { creative_type: 'attachment' } }
    turbo.StreamActions.refresh_creative_tree.call({ getAttribute: () => JSON.stringify({ action: 'created', creative }) })
    expect(drawnIds(container).sort()).toEqual(['2', '3'])
    pending[0].resolve(answer([2]))
    await flush()
    expect(drawnIds(container).sort()).toEqual(['2', '3'])
    expect(fetch).toHaveBeenCalledTimes(2)
    pending[1].resolve(answer([2, 3]))
    await expect(reloading).resolves.toBe(true)
    expect(drawnIds(container)).toEqual(['2', '3'])
  })

  test('the newest read is the only one that counts as latest', async () => {
    let first
    let second
    readBranch(container, (isLatest) => { first = isLatest })
    expect(first()).toBe(true)
    const done = readBranch(container, (isLatest) => { second = isLatest; return 'drawn' })
    expect(first()).toBe(false)
    expect(second()).toBe(true)
    await expect(done).resolves.toBe('drawn')
  })

  test('the latest read settles with whether the branch holds rows, even when it failed or never ran', async () => {
    await expect(latestBranchRead(container)).resolves.toBe(false)
    readBranch(container, () => Promise.reject(new Error('offline'))).catch(() => {})
    container.innerHTML = '<creative-tree-row creative-id="2"></creative-tree-row>'
    await expect(latestBranchRead(container)).resolves.toBe(true)
  })

  test('an expansion answered after a later read leaves what that read drew', async () => {
    const opening = controller.ensureLoaded(row, container)
    const moved = expandBranchWithChildren(row, container)
    pending[1].resolve(answer([2, 3]))
    await expect(moved).resolves.toBe(true)
    pending[0].resolve(answer([2]))
    await expect(opening).resolves.toBe(true)
    expect(drawnIds(container)).toEqual(['2', '3'])
    expect(row.hasChildren).toBe(true)
    expect(row.loadingChildren).toBe(false)
  })

  test('an expansion answered before the later read waits for it', async () => {
    const opening = controller.ensureLoaded(row, container)
    const moved = expandBranchWithChildren(row, container)
    pending[0].resolve(answer([2]))
    await flush()
    expect(drawnIds(container)).toEqual([])
    pending[1].resolve(answer([2, 3]))
    await expect(opening).resolves.toBe(true)
    await moved
    expect(drawnIds(container)).toEqual(['2', '3'])
  })

  test('an expansion that fails after a later read does not mark the branch empty', async () => {
    const opening = controller.ensureLoaded(row, container)
    const moved = expandBranchWithChildren(row, container)
    pending[1].resolve(answer([3]))
    await moved
    pending[0].reject(new Error('offline'))
    await expect(opening).resolves.toBe(true)
    expect(row.hasChildren).toBe(true)
    expect(drawnIds(container)).toEqual(['3'])
  })

  test('a branch read answered after a later expansion leaves what the expansion drew', async () => {
    const hovered = expandBranchWithChildren(row, container)
    const opening = controller.ensureLoaded(row, container)
    pending[1].resolve(answer([2, 3]))
    await expect(opening).resolves.toBe(true)
    pending[0].resolve(answer([2]))
    await expect(hovered).resolves.toBe(true)
    expect(drawnIds(container)).toEqual(['2', '3'])
  })

  test('a lone expansion still draws its answer and a lone failure leaves the branch to be retried', async () => {
    const opening = controller.ensureLoaded(row, container)
    pending[0].resolve(answer([2]))
    await expect(opening).resolves.toBe(true)
    expect(drawnIds(container)).toEqual(['2'])

    container.dataset.loaded = 'false'
    const failing = controller.ensureLoaded(row, container)
    pending[1].reject(new Error('offline'))
    await expect(failing).resolves.toBeNull()
    expect(row.hasChildren).toBe(true)
    expect(container.dataset.loaded).toBe('false')
  })

  test('a read superseded by one that failed leaves the branch to be retried', async () => {
    const first = controller.ensureLoaded(row, container)
    const second = controller.ensureLoaded(row, container)
    pending[1].reject(new Error('offline'))
    await expect(second).resolves.toBeNull()
    pending[0].resolve(answer([2]))
    await expect(first).resolves.toBeNull()
    expect(row.hasChildren).not.toBe(false)
    expect(container.dataset.loaded).toBe('false')
  })
})
