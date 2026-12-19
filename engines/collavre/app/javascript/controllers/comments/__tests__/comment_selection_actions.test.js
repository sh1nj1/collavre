/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const confirmDialog = jest.fn()
const alertDialog = jest.fn()
jest.unstable_mockModule('../../../lib/utils/dialog', () => ({ confirmDialog, alertDialog }))
const { mergeSelectedComments, branchSelectedComments, openMoveModal, moveSelectedComments } =
  await import('../comment_selection_actions')

const originalFetch = global.fetch
let host
beforeEach(() => {
  document.head.innerHTML = '<meta name="csrf-token" content="token">'
  document.body.innerHTML = '<div id="link-creative-modal"></div>'
  global.fetch = jest.fn()
  confirmDialog.mockResolvedValue(true)
  host = {
    element: document.createElement('div'), selection: new Set(['11', '12']),
    creativeId: '7', currentTopicId: '9', clearSelection: jest.fn(),
    notifySelectionChange: jest.fn(), switchToTopic: jest.fn(), loadInitialComments: jest.fn(),
  }
})
afterEach(() => {
  global.fetch = originalFetch
  document.body.replaceChildren()
  document.head.replaceChildren()
  jest.clearAllMocks()
  jest.restoreAllMocks()
})

test('merge requires two messages and confirmation, then waits for broadcast', async () => {
  host.selection.delete('12')
  await mergeSelectedComments(host)
  expect(confirmDialog).not.toHaveBeenCalled()
  host.selection.add('12')
  confirmDialog.mockResolvedValueOnce(false)
  await mergeSelectedComments(host)
  expect(fetch).not.toHaveBeenCalled()
  fetch.mockResolvedValueOnce({ status: 202 })
  await mergeSelectedComments(host)
  expect(fetch).toHaveBeenCalledWith('/creatives/7/comments/merge', expect.objectContaining({
    body: JSON.stringify({ comment_ids: ['11', '12'] }),
  }))
  expect(host.clearSelection).toHaveBeenCalledTimes(1)
  expect(host.loadInitialComments).not.toHaveBeenCalled()
})

test('branch includes the current topic and switches to the returned topic', async () => {
  fetch.mockResolvedValue({ ok: true, json: async () => ({ topic: { id: 16 } }) })
  await branchSelectedComments(host)
  expect(JSON.parse(fetch.mock.calls[0][1].body)).toEqual({ comment_ids: ['11', '12'], topic_id: '9' })
  expect(host.clearSelection).toHaveBeenCalled()
  expect(host.switchToTopic).toHaveBeenCalledWith(16)
})

test.each([mergeSelectedComments, branchSelectedComments])('%p preserves selection on request errors', async action => {
  jest.spyOn(console, 'error').mockImplementation(() => {})
  fetch.mockResolvedValueOnce({ ok: false, json: async () => ({ error: 'rejected' }) })
  await action(host)
  expect(alertDialog).toHaveBeenCalledWith('rejected')
  fetch.mockRejectedValueOnce(new Error('offline'))
  await action(host)
  expect(alertDialog).toHaveBeenCalledTimes(2)
  expect(host.clearSelection).not.toHaveBeenCalled()
})

test('move opens one picker and refreshes the list after choosing a target', async () => {
  const open = jest.fn()
  host.application = { getControllerForElementAndIdentifier: () => ({ open }) }
  host.moveSelectedComments = id => moveSelectedComments(host, id)
  const event = { currentTarget: document.createElement('button') }
  openMoveModal(host, event)
  openMoveModal(host, event)
  expect(open).toHaveBeenCalledTimes(1)
  const [, select, close] = open.mock.calls[0]
  fetch.mockResolvedValue({ ok: true, json: async () => ({}) })
  select({ id: 8 })
  await new Promise(resolve => setTimeout(resolve, 0))
  expect(JSON.parse(fetch.mock.calls[0][1].body)).toEqual({ comment_ids: ['11', '12'], target_creative_id: 8 })
  expect(host.clearSelection).toHaveBeenCalled()
  expect(host.loadInitialComments).toHaveBeenCalled()
  close()
  expect(host.movingComments).toBe(false)
  expect(host.notifySelectionChange).toHaveBeenCalledTimes(2)
})

test('missing destinations release the move guard', () => {
  jest.spyOn(console, 'error').mockImplementation(() => {})
  host.application = { getControllerForElementAndIdentifier: () => null }
  openMoveModal(host, {})
  expect(host.movingComments).toBe(false)
  document.body.replaceChildren()
  openMoveModal(host, {})
  expect(host.movingComments).toBe(false)
  host.selection.clear()
  openMoveModal(host, {})
  expect(alertDialog).toHaveBeenCalled()
})

test('the bulk selector precedes the typing row and toggles all messages', async () => {
  const { updateSelectionActionBar, selectAll } = await import('../comment_selection_actions')
  host.element.innerHTML = '<div id="typing-indicator-row"></div><input class="comment-select-checkbox">'
  host.listTarget = host.element
  host.selectCheckboxes = jest.fn()
  host.selectAll = () => selectAll(host)
  updateSelectionActionBar(host)
  const bar = host.element.firstElementChild
  expect(bar.className).toBe('selection-action-bar')
  const toggle = bar.querySelector('input')
  toggle.checked = true
  toggle.dispatchEvent(new Event('change'))
  expect(host.selectCheckboxes.mock.calls[0][0]).toHaveLength(1)
  toggle.checked = false
  toggle.dispatchEvent(new Event('change'))
  expect(host.clearSelection).toHaveBeenCalled()
})

test('dragging without a row is ignored and a successful move refreshes the list', async () => {
  const { handleDragStart, handleMoveToTopic } = await import('../comment_selection_actions')
  const event = { target: host.element, preventDefault: jest.fn() }
  handleDragStart(host, event)
  expect(event.preventDefault).toHaveBeenCalled()
  fetch.mockResolvedValue({ ok: true })
  await handleMoveToTopic(host, { detail: { commentIds: ['11'], targetTopicId: '4' } })
  expect(JSON.parse(fetch.mock.calls[0][1].body)).toEqual({ comment_ids: ['11'], target_topic_id: '4' })
  expect(host.clearSelection).toHaveBeenCalled()
  expect(host.loadInitialComments).toHaveBeenCalled()
})
