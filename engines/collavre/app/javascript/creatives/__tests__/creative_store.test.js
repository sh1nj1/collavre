/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { creativeStore } from '../creative_store'

const refreshMovedRowsProgress = jest.fn()
jest.unstable_mockModule('../row_progress', () => ({ refreshMovedRowsProgress }))
const reloadBranch = jest.fn()
jest.unstable_mockModule('../drag_drop/reload_branch', () => ({ reloadBranch }))
const { refreshCreatedBranch } = await import('../refresh_created_branch')

beforeEach(() => {
  document.body.innerHTML = `<div id="creatives" data-loaded="true">
    <creative-tree-row creative-id="5"></creative-tree-row>
    <div id="creative-children-5" data-loaded="true" data-load-url="/children"></div>
  </div>`
  window.Stimulus = { getControllerForElementAndIdentifier: () => ({}) }
  reloadBranch.mockClear()
  refreshMovedRowsProgress.mockClear()
})

afterEach(() => { delete window.Stimulus })

function setup() {
  const tree = document.getElementById('creatives')
  const row = tree.firstElementChild
  const branch = row.nextElementSibling
  creativeStore.patch(row, { id: 5, children_container: {
    id: branch.id, load_url: '/children', nodes: [{ id: 9 }],
  } })
  return { tree, row, branch }
}

test('a row patch preserves branch identity without retaining nested payloads', () => {
  const { tree, row, branch } = setup()
  creativeStore.patch(row, { id: 5, progress: 1 })
  expect(creativeStore.get(row).branch.nodes).toBeUndefined()
  expect(refreshCreatedBranch(tree, branch, { parent_id: 5, ancestors: [{ id: 2 }] })).toBe(true)
  expect(reloadBranch).toHaveBeenCalledWith(row)
  expect(refreshMovedRowsProgress).toHaveBeenCalledWith({ fromParentIds: [5], ancestorIds: [2] })
  creativeStore.patch(row, { id: 8, children_container: null })
  expect(creativeStore.get(row)).toEqual({ id: 8, branch: null })
})

test.each(['cursor', 'duplicate', 'unloaded', 'changed', 'filtered', 'root', 'linked'])('%s keeps full reconciliation', mode => {
  const { tree, row, branch } = setup()
  if (mode === 'cursor') tree.dataset.partialTree = 'true'
  if (mode === 'duplicate') tree.append(branch.cloneNode())
  if (mode === 'unloaded') branch.dataset.loaded = 'false'
  if (mode === 'changed') branch.dataset.loadUrl = '/other'
  if (mode === 'filtered') tree.setAttribute('data-creatives--tree-url-value', '/?search=test')
  if (mode === 'linked') row.dataset.originId = '7'
  expect(refreshCreatedBranch(tree, mode === 'root' ? tree : branch, { parent_id: 5 })).toBe(false)
  expect(reloadBranch).not.toHaveBeenCalled()
})
