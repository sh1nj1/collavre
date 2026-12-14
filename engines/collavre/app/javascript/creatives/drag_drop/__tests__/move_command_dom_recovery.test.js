/**
 * @jest-environment jsdom
 */

// The right-hand creative tree moves the row before the server has agreed to
// anything, so every non-success outcome has to put the DOM back. That recovery
// is adapter work — `move_command.js` stays DOM-free — and this file pins the
// seam between the two.
import { jest } from '@jest/globals'
const refreshMovedBranchProgress = jest.fn()
const branchShownElsewhere = jest.fn(() => false)
const refreshMovedRowsProgress = jest.fn()
jest.unstable_mockModule('../../row_progress', () => ({
  branchShownElsewhere, refreshMovedBranchProgress, refreshMovedRowsProgress,
}))
const expandBranchWithChildren = jest.fn(() => Promise.resolve(true))
jest.unstable_mockModule('../../branch_expansion', () => ({ expandBranchWithChildren }))
const {
  createMoveContext,
  applyMove,
  revertMove,
  renderCommittedMove,
  runMoveWithDomRecovery,
  reloadBranch,
  landedInPlace,
} = await import('../operations')
const { createMoveCommand, InvalidMoveCommandError } = await import('../move_command')

function mountTree() {
  document.body.innerHTML = `
    <div id="creatives">
      <creative-tree-row creative-id="3" parent-id="1" level="2">
        <div class="creative-tree" id="creative-3" data-id="3" data-level="2"></div>
      </creative-tree-row>
      <creative-tree-row creative-id="9" parent-id="1" level="2">
        <div class="creative-tree" id="creative-9" data-id="9" data-level="2"></div>
      </creative-tree-row>
    </div>
  `

  return {
    draggedRow: document.querySelector('creative-tree-row[creative-id="3"]'),
    targetRow: document.querySelector('creative-tree-row[creative-id="9"]'),
  }
}

// Drops row 3 onto row 9 as a child, exactly as the drop handler does, and
// hands back what the adapter needs to undo it.
function optimisticallyDropAsChild() {
  const { draggedRow, targetRow } = mountTree()
  const draggedState = { row: draggedRow, parentId: '1', level: 2, isRoot: false }
  const moveContext = createMoveContext(draggedState, targetRow, null)
  const { newParentId } = applyMove({
    direction: 'child',
    targetRow,
    draggedState,
    draggedChildren: null,
    moveContext,
  })

  return { draggedRow, targetRow, moveContext, newParentId }
}

function childrenContainer() {
  return document.getElementById('creative-children-9')
}

function topLevelRowIds() {
  return Array.from(document.querySelectorAll('#creatives > creative-tree-row'))
    .map((row) => row.getAttribute('creative-id'))
}

const COMMAND = () => createMoveCommand({ ids: ['3'], targetId: '9', direction: 'child' })

afterEach(() => {
  document.body.innerHTML = ''
  refreshMovedBranchProgress.mockClear()
  refreshMovedRowsProgress.mockClear()
  expandBranchWithChildren.mockClear()
})

// No refetch follows a move the list keeps as rendered, so the roll-up of the
// branch it left and the one it joined has to be refreshed with it.
test('an accepted in-place move refreshes the progress of both branches', async () => {
  const { moveContext, newParentId } = optimisticallyDropAsChild()

  await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: newParentId,
    execute: jest.fn().mockResolvedValue({ status: 'success', ok: true }),
  })

  expect(refreshMovedBranchProgress).toHaveBeenCalledTimes(1)
  expect(refreshMovedBranchProgress).toHaveBeenCalledWith('1', '9')
})

test.each([
  ['a move the list will refetch anyway', { rendered: false }, 'success'],
  ['a move with no optimistic DOM', null, 'success'],
  ['a rejected move', { rendered: true }, 'failure'],
])('%s leaves branch progress alone', async (_name, overrides, status) => {
  const { moveContext, newParentId } = optimisticallyDropAsChild()

  await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext: overrides && Object.assign(moveContext, overrides),
    attemptedParentId: newParentId,
    execute: jest.fn().mockResolvedValue({ status, ok: status === 'success' }),
  })

  expect(refreshMovedBranchProgress).not.toHaveBeenCalled()
})

// `rendered` lets the tree skip its refetch after the drop. A row dropped into a
// branch whose children were never fetched is the only one on screen there, so
// that move is still rendered, and marks the branch to be read once it lands.
test.each([
  ['beside a row', 'up', () => {}, false],
  ['into a row with no children', 'child', () => {}, false],
  ['into a loaded branch', 'child', (target) => {
    target.setAttribute('has-children', '')
    target.insertAdjacentHTML('afterend', '<div class="creative-children" id="creative-children-9" data-loaded="true"></div>')
  }, false],
  ['into a branch that was never loaded', 'child', (target) => {
    target.setAttribute('has-children', '')
    target.insertAdjacentHTML('afterend', '<div class="creative-children" id="creative-children-9" data-loaded="false"></div>')
  }, true],
  ['into a branch with no container yet', 'child', (target) => target.setAttribute('has-children', ''), true],
])('a move %s records whether the branch it joined has to be read', (_name, direction, arrange, unloadedBranch) => {
  const { draggedRow, targetRow } = mountTree()
  arrange(targetRow)
  const draggedState = { row: draggedRow, parentId: '1', level: 2, isRoot: false }
  const moveContext = createMoveContext(draggedState, targetRow, null)

  applyMove({ direction, targetRow, draggedState, draggedChildren: null, moveContext })

  expect(moveContext.rendered).toBe(true)
  expect(moveContext.unloadedBranch).toBe(unloadedBranch)
})

function unloadedTarget(targetRow, loadUrl = '/creatives/9/children?level=3') {
  targetRow.setAttribute('has-children', '')
  targetRow.insertAdjacentHTML(
    'afterend',
    `<div class="creative-children" id="creative-children-9" data-loaded="false" data-load-url="${loadUrl}"></div>`
  )
}

function refetchListener() {
  const refetch = jest.fn()
  document.addEventListener('creative-sync:refetch', refetch, { once: true })
  return refetch
}

test('defers an unsafe branch read before fetching and again before rendering', async () => {
  const { targetRow } = mountTree()
  unloadedTarget(targetRow)
  const refetch = refetchListener()
  const deferBranchReload = jest.fn().mockReturnValueOnce(true).mockReturnValueOnce(false).mockReturnValueOnce(true)
  const original = window.Stimulus
  window.Stimulus = { getControllerForElementAndIdentifier: () => ({ deferBranchReload }) }
  try {
    await reloadBranch(targetRow)
    expect(expandBranchWithChildren).not.toHaveBeenCalled()
    expandBranchWithChildren.mockImplementationOnce((_row, _container, { isCurrent }) => Promise.resolve(isCurrent()))
    await expect(reloadBranch(targetRow)).resolves.toBe(false)
    expect(deferBranchReload).toHaveBeenLastCalledWith(targetRow, reloadBranch)
    expect(refetch).not.toHaveBeenCalled()
  } finally {
    window.Stimulus = original
  }
})

// A second move can land while the first one's branch is still being read. The
// answer on its way may still list a row that has since left, so it is thrown
// away and the branch is read again.
test('a branch read that another move overtook is read again', async () => {
  const { draggedRow, targetRow } = mountTree()
  unloadedTarget(targetRow)
  const refetch = refetchListener()
  const answers = []
  expandBranchWithChildren.mockImplementationOnce((_row, _container, { isCurrent }) => (
    new Promise((resolve) => answers.push(() => resolve(isCurrent())))
  ))

  const reading = reloadBranch(targetRow)
  const draggedState = { row: draggedRow, parentId: '1', level: 2, isRoot: false }
  applyMove({ direction: 'up', targetRow, draggedState, draggedChildren: null, moveContext: createMoveContext(draggedState, targetRow, null) })
  answers[0]()

  await expect(reading).resolves.toBe(true)
  expect(expandBranchWithChildren).toHaveBeenCalledTimes(2)
  expect(refetch).not.toHaveBeenCalled()
})

test('an overtaken read of a branch that has left the list is dropped', async () => {
  const { draggedRow, targetRow } = mountTree()
  unloadedTarget(targetRow)
  const refetch = refetchListener()
  expandBranchWithChildren.mockImplementationOnce((_row, _container, { isCurrent }) => {
    const draggedState = { row: draggedRow, parentId: '1', level: 2, isRoot: false }
    applyMove({ direction: 'down', targetRow, draggedState, draggedChildren: null, moveContext: createMoveContext(draggedState, targetRow, null) })
    targetRow.remove()
    return Promise.resolve(isCurrent())
  })

  await expect(reloadBranch(targetRow)).resolves.toBe(false)

  expect(expandBranchWithChildren).toHaveBeenCalledTimes(1)
  expect(refetch).not.toHaveBeenCalled()
})

// Only the branch the row joined is read from the server; every row outside it
// stays as it is.
test('a drop into a branch that was never loaded reads that branch once it lands', async () => {
  const { draggedRow, targetRow } = mountTree()
  unloadedTarget(targetRow)
  const refetch = refetchListener()
  const draggedState = { row: draggedRow, parentId: '1', level: 2, isRoot: false }
  const moveContext = createMoveContext(draggedState, targetRow, null)
  applyMove({ direction: 'child', targetRow, draggedState, draggedChildren: null, moveContext })

  await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: '9',
    execute: jest.fn().mockResolvedValue({ status: 'success', ok: true }),
  })
  await Promise.resolve()

  expect(expandBranchWithChildren).toHaveBeenCalledWith(targetRow, childrenContainer(), { isCurrent: expect.any(Function) })
  expect(refetch).not.toHaveBeenCalled()
})

test('a rejected drop into a branch that was never loaded reads nothing', async () => {
  const { draggedRow, targetRow } = mountTree()
  unloadedTarget(targetRow)
  const draggedState = { row: draggedRow, parentId: '1', level: 2, isRoot: false }
  const moveContext = createMoveContext(draggedState, targetRow, null)
  applyMove({ direction: 'child', targetRow, draggedState, draggedChildren: null, moveContext })

  await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: '9',
    execute: jest.fn().mockResolvedValue({ status: 'failure', ok: false }),
  })

  expect(expandBranchWithChildren).not.toHaveBeenCalled()
  expect(topLevelRowIds()).toEqual(['3', '9'])
})

test.each([
  ['cannot be read', (targetRow) => {
    unloadedTarget(targetRow)
    expandBranchWithChildren.mockResolvedValueOnce(false)
  }],
  ['has no address to read from', (targetRow) => targetRow.setAttribute('has-children', '')],
])('a branch that %s leaves the list to refetch itself', async (_name, arrange) => {
  const { targetRow } = mountTree()
  arrange(targetRow)
  const refetch = refetchListener()

  await expect(reloadBranch(targetRow)).resolves.toBe(false)

  expect(refetch).toHaveBeenCalled()
})

// A branch drawn a second time (a linked placement) changes in rows the move
// does not touch, whichever side of the move it is on.
test.each([
  ['out of a branch shown elsewhere', 'up', '3'],
  ['beside a row in a branch shown elsewhere', 'up', '1'],
  ['into a row shown elsewhere', 'child', '9'],
])('a move %s does not claim the tree is up to date', (_name, direction, elsewhere) => {
  const { draggedRow, targetRow } = mountTree()
  branchShownElsewhere.mockImplementation((id) => id === elsewhere)
  const draggedState = { row: draggedRow, parentId: '1', level: 2, isRoot: false }
  const moveContext = createMoveContext(draggedState, targetRow, null)

  applyMove({ direction, targetRow, draggedState, draggedChildren: null, moveContext })
  branchShownElsewhere.mockImplementation(() => false)

  expect(moveContext.rendered).toBe(false)
})

// The children of a collapsed branch are fetched later, at the level its load
// URL names, so a move to another depth has to rewrite that URL too.
test('a move to another depth carries the lazy-load level of every branch below it', () => {
  const { draggedRow, targetRow } = mountTree()
  draggedRow.insertAdjacentHTML('afterend', `
    <div class="creative-children" id="creative-children-3" data-level="3" data-loaded="true" data-load-url="/creatives/3/children?level=3&select_mode=0">
      <creative-tree-row creative-id="4" parent-id="3" level="3"></creative-tree-row>
      <div class="creative-children" id="creative-children-4" data-loaded="false" data-load-url="/creatives/4/children?select_mode=0&level=4"></div>
      <creative-tree-row creative-id="5" parent-id="3" level="3"></creative-tree-row>
      <div class="creative-children" id="creative-children-5"></div>
    </div>`)
  const draggedChildren = document.getElementById('creative-children-3')
  const draggedState = { row: draggedRow, parentId: '1', level: 2, isRoot: false }
  const moveContext = createMoveContext(draggedState, targetRow, draggedChildren)

  const { newParentId } = applyMove({ direction: 'child', targetRow, draggedState, draggedChildren, moveContext })

  expect(moveContext.rendered).toBe(true)
  expect(draggedChildren.dataset.level).toBe('4')
  expect(draggedChildren.dataset.loadUrl).toBe('/creatives/3/children?level=4&select_mode=0')
  expect(document.getElementById('creative-children-4').dataset.loadUrl).toBe('/creatives/4/children?select_mode=0&level=5')
  expect(document.getElementById('creative-children-4').dataset.level).toBeUndefined()
  expect(document.getElementById('creative-children-5').dataset.loadUrl).toBeUndefined()

  revertMove(moveContext, newParentId)

  expect(draggedChildren.dataset.level).toBe('3')
  expect(draggedChildren.dataset.loadUrl).toBe('/creatives/3/children?level=3&select_mode=0')
  expect(document.getElementById('creative-children-4').dataset.loadUrl).toBe('/creatives/4/children?select_mode=0&level=4')
})

test('an accepted move leaves the optimistic DOM exactly where the drop put it', async () => {
  const { draggedRow, moveContext, newParentId } = optimisticallyDropAsChild()
  const execute = jest.fn().mockResolvedValue({ status: 'success', ok: true })

  const result = await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: newParentId,
    execute,
  })

  expect(result.status).toBe('success')
  expect(childrenContainer().contains(draggedRow)).toBe(true)
  expect(draggedRow.getAttribute('parent-id')).toBe('9')
})

test('a rejected move puts the row back under its original parent', async () => {
  const { draggedRow, moveContext, newParentId } = optimisticallyDropAsChild()
  const execute = jest.fn().mockResolvedValue({ status: 'failure', ok: false })

  await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: newParentId,
    execute,
  })

  expect(topLevelRowIds()).toEqual(['3', '9'])
  expect(draggedRow.getAttribute('parent-id')).toBe('1')
  expect(draggedRow.getAttribute('level')).toBe('2')
  // ensureChildrenContainer created it for the optimistic drop; the undo takes
  // it away again so row 9 does not keep a phantom expand arrow.
  expect(childrenContainer()).toBeNull()
  expect(document.querySelector('creative-tree-row[creative-id="9"]').hasAttribute('has-children'))
    .toBe(false)
})

test('a transport failure recovers the DOM just like a rejection', async () => {
  const { draggedRow, moveContext, newParentId } = optimisticallyDropAsChild()
  const execute = jest.fn().mockResolvedValue({
    status: 'failure',
    ok: false,
    failures: [{ id: '3', reason: 'network_error' }],
  })

  await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: newParentId,
    execute,
  })

  expect(topLevelRowIds()).toEqual(['3', '9'])
  expect(draggedRow.getAttribute('parent-id')).toBe('1')
})

test('a partial result recovers the DOM — half a move is not a move', async () => {
  const { draggedRow, moveContext, newParentId } = optimisticallyDropAsChild()
  const execute = jest.fn().mockResolvedValue({ status: 'partial', ok: false })

  await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: newParentId,
    execute,
  })

  expect(topLevelRowIds()).toEqual(['3', '9'])
  expect(draggedRow.getAttribute('parent-id')).toBe('1')
})

test('a failure without an optimistic context is reported without touching the DOM', async () => {
  mountTree()
  const execute = jest.fn().mockResolvedValue({ status: 'partial', ok: false })

  const result = await runMoveWithDomRecovery({
    command: createMoveCommand({ ids: ['3'], targetId: '9', direction: 'child', mode: 'link' }),
    execute,
  })

  expect(result.status).toBe('partial')
  expect(topLevelRowIds()).toEqual(['3', '9'])
})

test('an invalid command recovers the DOM and surfaces the error', async () => {
  const { draggedRow, moveContext, newParentId } = optimisticallyDropAsChild()

  await expect(runMoveWithDomRecovery({
    command: { ids: [], targetId: '9', direction: 'child' },
    moveContext,
    attemptedParentId: newParentId,
  })).rejects.toThrow(InvalidMoveCommandError)

  expect(topLevelRowIds()).toEqual(['3', '9'])
  expect(draggedRow.getAttribute('parent-id')).toBe('1')
})

test('the command reaches the server through the injected api', async () => {
  const { moveContext, newParentId } = optimisticallyDropAsChild()
  const sendNewOrder = jest.fn().mockResolvedValue({ ok: true, status: 200 })

  const result = await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: newParentId,
    api: { sendNewOrder },
  })

  expect(sendNewOrder).toHaveBeenCalledWith({ draggedId: '3', targetId: '9', direction: 'child' })
  expect(result.status).toBe('success')
})

test('the real reorder path reverts the DOM on a 403', async () => {
  const { draggedRow, moveContext, newParentId } = optimisticallyDropAsChild()
  const sendNewOrder = jest.fn().mockResolvedValue({ ok: false, status: 403 })

  const result = await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: newParentId,
    api: { sendNewOrder },
  })

  expect(result.failures[0].reason).toBe('permission_denied')
  expect(topLevelRowIds()).toEqual(['3', '9'])
  expect(draggedRow.getAttribute('parent-id')).toBe('1')
})

test('a command runner that throws synchronously still triggers recovery', async () => {
  const { draggedRow, moveContext, newParentId } = optimisticallyDropAsChild()
  const execute = jest.fn(() => { throw new Error('boom') })

  await expect(runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: newParentId,
    execute,
  })).rejects.toThrow('boom')

  expect(topLevelRowIds()).toEqual(['3', '9'])
  expect(draggedRow.getAttribute('parent-id')).toBe('1')
})

test('a move swallowed by the login redirect reverts the optimistic DOM', async () => {
  const { draggedRow, moveContext, newParentId } = optimisticallyDropAsChild()
  const sendNewOrder = jest.fn().mockResolvedValue({ ok: true, status: 200, redirected: true })

  const result = await runMoveWithDomRecovery({
    command: COMMAND(),
    moveContext,
    attemptedParentId: newParentId,
    api: { sendNewOrder },
  })

  expect(result.failures[0].reason).toBe('authentication_required')
  expect(topLevelRowIds()).toEqual(['3', '9'])
  expect(draggedRow.getAttribute('parent-id')).toBe('1')
})

test('an omitted move intent rejects without changing the existing tree', async () => {
  mountTree()
  const before = document.getElementById('creatives').innerHTML

  await expect(runMoveWithDomRecovery()).rejects.toThrow(InvalidMoveCommandError)

  expect(document.getElementById('creatives').innerHTML).toBe(before)
})

test('moving the open creative leaves its rendered children in place', () => {
  const { draggedRow } = mountTree()
  document.getElementById('creatives').dataset.loaded = 'true'
  document.body.insertAdjacentHTML('afterbegin', '<creative-tree-row creative-id="1" is-title></creative-tree-row>')

  expect(renderCommittedMove('1', '99', 'child')).toBe(true)
  expect(document.querySelector('creative-tree-row[creative-id="3"]')).toBe(draggedRow)
})

test('a visible menu move reuses the moved row and refreshes branch progress', () => {
  const { draggedRow } = mountTree()
  document.getElementById('creatives').dataset.loaded = 'true'

  expect(renderCommittedMove('3', '9', 'child', { ancestorIds: ['1', '9'] })).toBe(true)
  expect(childrenContainer().firstElementChild).toBe(draggedRow)
  expect(refreshMovedRowsProgress).toHaveBeenCalledWith({ fromParentIds: ['1'], toParentId: '9', ancestorIds: ['1', '9'] })
})

test.each(['unloaded tree', 'filtered tree', 'linked source branch', 'nested selection'])(
  'a menu move in a %s leaves reconciliation to the server',
  (reason) => {
    const { draggedRow, targetRow } = mountTree()
    const tree = document.getElementById('creatives')
    tree.dataset.loaded = String(reason !== 'unloaded tree')
    if (reason === 'filtered tree') tree.setAttribute('data-creatives--tree-url-value', '/creatives?search=test')
    if (reason === 'linked source branch') branchShownElsewhere.mockImplementationOnce(() => true)
    const ids = reason === 'nested selection' ? ['3', '9'] : '3'

    expect(renderCommittedMove(ids, '9', 'child')).toBe(false)
    expect(draggedRow.parentElement).toBe(tree)
    expect(targetRow.parentElement).toBe(tree)
    expect(refreshMovedRowsProgress).not.toHaveBeenCalled()
  }
)

function mountList(ids, { title = '1' } = {}) {
  document.body.innerHTML = `
    <creative-tree-row creative-id="${title}" is-title></creative-tree-row>
    <div id="creatives" data-loaded="true">${ids.map((id) => `
      <creative-tree-row creative-id="${id}" parent-id="${title}" level="1">
        <div class="creative-tree" id="creative-${id}" data-id="${id}" data-level="1"></div>
      </creative-tree-row>`).join('')}
    </div>
  `
  return document.getElementById('creatives')
}

// The server places a selection next to the target as one run, in the order it
// was selected, and the list has to end up showing the same order.
test.each([
  ['down', ['2', '4'], '5', ['3', '5', '2', '4']],
  ['up', ['4', '5'], '2', ['4', '5', '2', '3']],
])('a multi-row move %s keeps the selection order', (direction, ids, targetId, order) => {
  mountList(['2', '3', '4', '5'])

  expect(renderCommittedMove(ids, targetId, direction)).toBe(true)

  expect(topLevelRowIds()).toEqual(order)
})

test('a multi-row move into a row appends the selection in order', () => {
  mountList(['2', '3', '4'])

  expect(renderCommittedMove(['4', '3'], '2', 'child')).toBe(true)

  const moved = Array.from(document.querySelectorAll('#creative-children-2 > creative-tree-row'))
  expect(moved.map((row) => row.getAttribute('creative-id'))).toEqual(['4', '3'])
  expect(moved.map((row) => row.getAttribute('parent-id'))).toEqual(['2', '2'])
  expect(refreshMovedRowsProgress).toHaveBeenCalledWith({ fromParentIds: ['1', '1'], toParentId: '2', ancestorIds: [] })
})

test('a move into a branch that was never loaded reads only that branch', () => {
  const tree = mountList(['3', '9'])
  const targetRow = tree.querySelector('creative-tree-row[creative-id="9"]')
  unloadedTarget(targetRow)

  expect(renderCommittedMove('3', '9', 'child')).toBe(true)

  expect(expandBranchWithChildren).toHaveBeenCalledWith(targetRow, childrenContainer(), { isCurrent: expect.any(Function) })
  expect(topLevelRowIds()).toEqual(['9'])
})

// The creative the page is opened on has no row in the list: its children are
// the list, so a row dropped onto it joins the end.
test('a move onto the open creative joins the end of the list', () => {
  const tree = mountList(['2', '3'])
  tree.querySelector('creative-tree-row[creative-id="2"]').insertAdjacentHTML('afterend', `
    <div class="creative-children" id="creative-children-2" data-loaded="true">
      <creative-tree-row creative-id="7" parent-id="2" level="2"></creative-tree-row>
    </div>`)

  expect(renderCommittedMove('7', '1', 'child')).toBe(true)

  expect(topLevelRowIds()).toEqual(['2', '3', '7'])
  const moved = tree.querySelector('creative-tree-row[creative-id="7"]')
  expect(moved.getAttribute('parent-id')).toBe('1')
  expect(moved.getAttribute('level')).toBe('1')
})

test('a move onto the open creative of an empty list is left to the server', () => {
  mountList([])

  expect(renderCommittedMove('7', '1', 'child')).toBe(false)
})

test('the only row of the list moving onto the open creative is left to the server', () => {
  mountList(['2'])

  expect(renderCommittedMove('2', '1', 'child')).toBe(false)
})

// A destination the list does not show takes the rows out of it, along with the
// branches drawn under them.
test.each([
  ['into a creative outside the list', 'child'],
  ['beside a creative outside the list', 'down'],
])('a move %s removes the moved rows', (_name, direction) => {
  const tree = mountList(['2', '3'])
  tree.querySelector('creative-tree-row[creative-id="2"]').insertAdjacentHTML(
    'afterend', '<div class="creative-children" id="creative-children-2" data-loaded="true"></div>'
  )

  expect(renderCommittedMove('2', '99', direction, { ancestorIds: ['1'] })).toBe(true)

  expect(topLevelRowIds()).toEqual(['3'])
  expect(document.getElementById('creative-children-2')).toBeNull()
  expect(refreshMovedRowsProgress).toHaveBeenCalledWith({ fromParentIds: ['1'], toParentId: undefined, ancestorIds: ['1'] })
})

test('the last row leaving the list brings its empty state back', () => {
  const tree = mountList(['2'])
  tree.insertAdjacentHTML('beforeend', '<template data-creatives-empty-state-template><p id="empty">Empty</p></template>')

  expect(renderCommittedMove('2', '99', 'child')).toBe(true)

  expect(tree.querySelector('creative-tree-row')).toBeNull()
})

// A row that was never drawn has no element to move, so the branch it joined is
// read again; the top of the list has no branch to read.
test('a row that was never drawn is read with the branch it joined', () => {
  const tree = mountList(['3', '9'])
  const targetRow = tree.querySelector('creative-tree-row[creative-id="9"]')
  unloadedTarget(targetRow)

  expect(renderCommittedMove(['3', '77'], '9', 'child')).toBe(true)

  expect(topLevelRowIds()).toEqual(['9'])
  expect(expandBranchWithChildren).toHaveBeenCalledWith(targetRow, childrenContainer(), { isCurrent: expect.any(Function) })
})

test.each([
  ['beside a row at the top of the list', '9', 'down'],
  ['into a row with no branch to read', '9', 'child'],
])('a row that was never drawn moving %s is left to the server', (_name, targetId, direction) => {
  mountList(['3', '9'])

  expect(renderCommittedMove('77', targetId, direction)).toBe(false)

  expect(topLevelRowIds()).toEqual(['3', '9'])
  expect(expandBranchWithChildren).not.toHaveBeenCalled()
})

test('a row that was never drawn moving outside the list changes nothing', () => {
  mountList(['3', '9'])

  expect(renderCommittedMove('77', '99', 'child', { ancestorIds: ['3'] })).toBe(true)

  expect(topLevelRowIds()).toEqual(['3', '9'])
  expect(refreshMovedRowsProgress).toHaveBeenCalledWith({ fromParentIds: [], toParentId: undefined, ancestorIds: ['3'] })
})

// Taking a row out of the list takes the editor inside it, and its unsaved
// draft, out too. The list's own reload waits for the edit, so it gets the move.
test.each([
  ['the open editor', (row) => row.insertAdjacentHTML('beforeend', '<form id="inline-edit-form-element"></form>')],
  ['a save on its way', (row) => { row.querySelector('.creative-tree').dataset.saveState = 'saving' }],
  ['the open editor on a child', (row) => row.insertAdjacentHTML(
    'afterend', '<div class="creative-children" id="creative-children-3"><form id="inline-edit-form-element"></form></div>'
  )],
])('a row holding %s is not removed from the list', (_name, arrange) => {
  const tree = mountList(['3', '9'])
  arrange(tree.querySelector('creative-tree-row[creative-id="3"]'))
  unloadedTarget(tree.querySelector('creative-tree-row[creative-id="9"]'))

  expect(renderCommittedMove('3', '99', 'child')).toBe(false)
  expect(renderCommittedMove(['3', '77'], '9', 'child')).toBe(false)

  expect(topLevelRowIds()).toEqual(['3', '9'])
  expect(expandBranchWithChildren).not.toHaveBeenCalled()
})

test('a row holding the open editor still moves to a place on screen', () => {
  const tree = mountList(['3', '9'])
  tree.querySelector('creative-tree-row[creative-id="3"]').insertAdjacentHTML('beforeend', '<form id="inline-edit-form-element"></form>')

  expect(renderCommittedMove('3', '9', 'down')).toBe(true)

  expect(topLevelRowIds()).toEqual(['9', '3'])
  expect(document.getElementById('inline-edit-form-element')).not.toBeNull()
})

test('a multi-row move that includes the open creative is left to the server', () => {
  mountList(['3', '9'])

  expect(renderCommittedMove(['1', '3'], '99', 'child')).toBe(false)
})

// The drop handler's verdict on whether the list still has to refetch.
describe('landedInPlace', () => {
  const detail = { mode: 'move', targetCreativeId: '9', direction: 'down' }

  test.each([
    ['a drop that was rejected', { rendered: true }, { ok: false }, false],
    ['a drop it moved and kept as rendered', { rendered: true }, { ok: true }, true],
    ['a drop it moved into a branch drawn twice', { rendered: false }, { ok: true }, false],
  ])('%s', (_name, moveContext, result, expected) => {
    expect(landedInPlace(moveContext, result, detail)).toBe(expected)
  })

  test('a link drop is never drawn in place', () => {
    mountList(['3', '9'])

    expect(landedInPlace(null, { ok: true, succeededIds: ['3'] }, { ...detail, mode: 'link' })).toBe(false)
    expect(topLevelRowIds()).toEqual(['3', '9'])
  })

  test('a drop that was not moved as it was dropped is drawn once it lands', () => {
    mountList(['3', '4', '9'])

    expect(landedInPlace(null, { ok: true, succeededIds: ['3', '4'], ancestorIds: ['1'] }, detail)).toBe(true)
    expect(topLevelRowIds()).toEqual(['9', '3', '4'])
    expect(refreshMovedRowsProgress).toHaveBeenCalledWith({ fromParentIds: ['1', '1'], toParentId: '1', ancestorIds: ['1'] })
  })
})

// The server answers a branch read with the saved state of its rows. What the
// user had open and checked on screen has to survive the branch being redrawn.
describe('the view of a branch that is read again', () => {
  const rowThree = (attributes = '', checked = '') => `
    <creative-tree-row creative-id="3" parent-id="9" level="2" ${attributes}>
      <input type="checkbox" class="select-creative-checkbox" value="3" ${checked}>
    </creative-tree-row>
    <div class="creative-children" id="creative-children-3" data-loaded="false" data-load-url="/creatives/3/children"></div>`
  const answerWith = (html, before = () => {}) => (_row, container) => {
    before()
    container.innerHTML = html
    return Promise.resolve(true)
  }
  const redrawnRow = () => childrenContainer().querySelector('creative-tree-row[creative-id="3"]')
  const settle = () => new Promise((resolve) => setTimeout(resolve))

  test('rows that were open and checked stay that way', async () => {
    const { draggedRow, targetRow } = mountTree()
    document.getElementById('creatives').setAttribute('data-select-mode-active', '')
    unloadedTarget(targetRow)
    draggedRow.remove()
    childrenContainer().innerHTML = rowThree('expanded', 'checked')
    expandBranchWithChildren.mockImplementationOnce(answerWith(rowThree()))

    await expect(reloadBranch(targetRow)).resolves.toBe(true)

    expect(expandBranchWithChildren).toHaveBeenCalledTimes(2)
    expect(expandBranchWithChildren).toHaveBeenLastCalledWith(
      redrawnRow(), document.getElementById('creative-children-3'), { isCurrent: expect.any(Function) }
    )
    expect(redrawnRow().querySelector('input').checked).toBe(true)
  })

  test('a row taken off the screen to be read with the branch comes back open', async () => {
    const tree = mountList(['3', '9'])
    tree.querySelector('creative-tree-row[creative-id="3"]').setAttribute('expanded', '')
    unloadedTarget(tree.querySelector('creative-tree-row[creative-id="9"]'))
    expandBranchWithChildren.mockImplementationOnce(answerWith(rowThree()))

    expect(renderCommittedMove(['3', '77'], '9', 'child')).toBe(true)
    await settle()

    expect(topLevelRowIds()).toEqual(['9'])
    expect(expandBranchWithChildren).toHaveBeenCalledTimes(2)
    expect(expandBranchWithChildren.mock.calls[1][0]).toBe(redrawnRow())
  })

  test('a move that lands while the view is put back has the branch read again', async () => {
    const { draggedRow, targetRow } = mountTree()
    unloadedTarget(targetRow)
    const draggedState = { row: draggedRow, parentId: '1', level: 2, isRoot: false }
    expandBranchWithChildren.mockImplementationOnce(answerWith('', () => {
      applyMove({ direction: 'up', targetRow, draggedState, draggedChildren: null, moveContext: createMoveContext(draggedState, targetRow, null) })
    }))

    await expect(reloadBranch(targetRow)).resolves.toBe(true)

    expect(expandBranchWithChildren).toHaveBeenCalledTimes(2)
  })

  const cronTask = (key, saved) => `
    <span data-cron-key="${key}">
      <input data-cron-badge-target="messageInput" value="${saved}" data-cron-saved-message="${saved}">
    </span>`
  const rowWithCron = (id, key, saved) => `
    <creative-tree-row creative-id="${id}" parent-id="9" level="2">${cronTask(key, saved)}</creative-tree-row>`
  const cronInput = (key) => childrenContainer().querySelector(`[data-cron-key="${key}"] input`)

  test('a cron message being typed survives the branch being redrawn', async () => {
    const { draggedRow, targetRow } = mountTree()
    unloadedTarget(targetRow)
    draggedRow.remove()
    childrenContainer().innerHTML = rowWithCron('3', 'cron-3', 'Saved')
    cronInput('cron-3').value = 'Typed, not saved'
    expandBranchWithChildren.mockImplementationOnce(
      answerWith(rowWithCron('3', 'cron-3', 'Saved') + rowWithCron('4', 'cron-4', 'Other'))
    )

    await expect(reloadBranch(targetRow)).resolves.toBe(true)

    expect(cronInput('cron-3').value).toBe('Typed, not saved')
    expect(cronInput('cron-4').value).toBe('Other')
  })

  test('a draft in a row taken off the screen to be read with the branch comes back', async () => {
    const tree = mountList(['3', '9'])
    const moved = tree.querySelector('creative-tree-row[creative-id="3"]')
    moved.insertAdjacentHTML('beforeend', cronTask('cron-3', 'Saved'))
    moved.querySelector('input').value = 'Typed, not saved'
    unloadedTarget(tree.querySelector('creative-tree-row[creative-id="9"]'))
    expandBranchWithChildren.mockImplementationOnce(answerWith(rowWithCron('3', 'cron-3', 'Saved')))

    expect(renderCommittedMove(['3', '77'], '9', 'child')).toBe(true)
    await settle()

    expect(cronInput('cron-3').value).toBe('Typed, not saved')
  })

  test('a draft is kept when another move has the branch read a second time', async () => {
    const { draggedRow, targetRow } = mountTree()
    unloadedTarget(targetRow)
    childrenContainer().innerHTML = rowWithCron('5', 'cron-5', 'Saved')
    cronInput('cron-5').value = 'Typed, not saved'
    const draggedState = { row: draggedRow, parentId: '1', level: 2, isRoot: false }
    // A move lands as the first answer is drawn, so the branch is read once more.
    expandBranchWithChildren.mockImplementationOnce(answerWith(rowWithCron('5', 'cron-5', 'Saved'), () => {
      applyMove({ direction: 'up', targetRow, draggedState, draggedChildren: null, moveContext: createMoveContext(draggedState, targetRow, null) })
    }))
    expandBranchWithChildren.mockImplementationOnce(answerWith(rowWithCron('5', 'cron-5', 'Saved')))

    await expect(reloadBranch(targetRow)).resolves.toBe(true)

    expect(cronInput('cron-5').value).toBe('Typed, not saved')
  })

  test('typing that follows a restored draft is not overwritten by the second pass', async () => {
    const { draggedRow, targetRow } = mountTree()
    unloadedTarget(targetRow)
    draggedRow.remove()
    childrenContainer().innerHTML = rowThree('expanded') + cronTask('cron-3', 'Saved')
    cronInput('cron-3').value = 'First draft'
    expandBranchWithChildren.mockImplementationOnce(answerWith(rowThree() + cronTask('cron-3', 'Saved')))
    // Restoring the open row reads its branch; the user keeps typing meanwhile.
    expandBranchWithChildren.mockImplementationOnce(() => {
      cronInput('cron-3').value = 'First draft, continued'
      return Promise.resolve(true)
    })

    await expect(reloadBranch(targetRow)).resolves.toBe(true)

    expect(cronInput('cron-3').value).toBe('First draft, continued')
  })

  test('a branch that cannot be read forgets what it kept', async () => {
    const { targetRow } = mountTree()
    unloadedTarget(targetRow)
    childrenContainer().innerHTML = rowWithCron('5', 'cron-5', 'Saved')
    cronInput('cron-5').value = 'Stale draft'
    expandBranchWithChildren.mockImplementationOnce(() => Promise.resolve(false))
    await expect(reloadBranch(targetRow)).resolves.toBe(false)

    expandBranchWithChildren.mockImplementationOnce(answerWith(rowWithCron('5', 'cron-5', 'Saved again')))
    childrenContainer().innerHTML = ''
    await expect(reloadBranch(targetRow)).resolves.toBe(true)

    expect(cronInput('cron-5').value).toBe('Saved again')
  })
})
