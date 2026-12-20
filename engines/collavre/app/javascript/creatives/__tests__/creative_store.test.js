/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { creativeStore } from '../creative_store'

const get = jest.fn().mockResolvedValue({ progress: 0.5 })
jest.unstable_mockModule('../../lib/api/creatives', () => ({ default: { get } }))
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
  get.mockClear()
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

test('a row patch preserves branch identity without retaining nested payloads', async () => {
  const { tree, row, branch } = setup()
  creativeStore.patch(row, { id: 5, progress: 1 })
  expect(creativeStore.get(row).branch.nodes).toBeUndefined()
  tree.insertAdjacentHTML('beforeend', '<creative-tree-row creative-id="2"></creative-tree-row>')
  expect(refreshCreatedBranch(tree, branch, { parent_id: 5, ancestors: [{ id: 2 }] })).toBe(true)
  expect(reloadBranch).toHaveBeenCalledWith(row)
  await Promise.resolve()
  expect(get.mock.calls.map(([id]) => id)).toEqual(['5', '2'])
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

test('attributes are cleared when a field disappears from the payload', async () => {
  const { setDatasetValue, normalizeBoolean } = await import('../tree_attributes')
  const element = document.createElement('div')
  setDatasetValue(null, 'level', 1)
  setDatasetValue(element, 'level', 2)
  expect(element.dataset.level).toBe('2')
  setDatasetValue(element, 'level', null)
  expect(element.dataset.level).toBeUndefined()
  expect(normalizeBoolean('true')).toBe(true)
  expect(normalizeBoolean('false')).toBe(false)
})

test('one scan serves repeated lookups until a placement changes', async () => {
  const { tree, row } = setup()
  const scan = jest.spyOn(tree, 'querySelectorAll')
  await creativeStore.withIndex(tree, async find => {
    expect(find(5)).toBe(row)
    row.append(document.createElement('button'))
    expect(find(7)).toBeNull()
    for (let i = 0; i < 1000; i++) expect(find('5')).toBe(row)
    expect(scan).toHaveBeenCalledTimes(1)
    const duplicate = row.cloneNode()
    tree.prepend(duplicate)
    expect(find('5')).toBe(duplicate)
    duplicate.setAttribute('creative-id', '7')
    await Promise.resolve()
    expect(find(5)).toBe(row)
    expect(find(7)).toBe(duplicate)
    row.remove()
    expect(find(5)).toBeNull()
  })
})

test('a collapsed link to an ancestor requires full reconciliation', () => {
  const { tree, row, branch } = setup()
  row.setAttribute('parent-id', '2')
  tree.insertAdjacentHTML('beforeend', `
    <creative-tree-row creative-id="2"></creative-tree-row>
    <creative-tree-row creative-id="3"></creative-tree-row>
    <creative-tree-row creative-id="4" parent-id="3" data-origin-id="2"></creative-tree-row>
  `)
  expect(refreshCreatedBranch(tree, branch, { parent_id: 5 })).toBe(false)
  expect(reloadBranch).not.toHaveBeenCalled()
})
