/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const confirmDialog = jest.fn()
const alertDialog = jest.fn()
jest.unstable_mockModule('../../../lib/utils/dialog', () => ({ confirmDialog, alertDialog }))
const { default: ListController } = await import('../list_controller')

const originalFetch = global.fetch
let host
beforeEach(() => {
  document.head.innerHTML = '<meta name="csrf-token" content="token">'
  document.body.innerHTML = '<div id="link-creative-modal"></div>'
  global.fetch = jest.fn()
  confirmDialog.mockResolvedValue(true)
  host = {
    __proto__: ListController.prototype,
    application: {},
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
  await host.mergeSelectedComments()
  expect(confirmDialog).not.toHaveBeenCalled()
  host.selection.add('12')
  confirmDialog.mockResolvedValueOnce(false)
  await host.mergeSelectedComments()
  expect(fetch).not.toHaveBeenCalled()
  fetch.mockResolvedValueOnce({ status: 202 })
  await host.mergeSelectedComments()
  expect(fetch).toHaveBeenCalledWith('/creatives/7/comments/merge', expect.objectContaining({
    body: JSON.stringify({ comment_ids: ['11', '12'] }),
  }))
  expect(host.clearSelection).toHaveBeenCalledTimes(1)
  expect(host.loadInitialComments).not.toHaveBeenCalled()
})

test('branch includes the current topic and switches to the returned topic', async () => {
  fetch.mockResolvedValue({ ok: true, json: async () => ({ topic: { id: 16 } }) })
  await host.branchSelectedComments()
  expect(JSON.parse(fetch.mock.calls[0][1].body)).toEqual({ comment_ids: ['11', '12'], topic_id: '9' })
  expect(host.clearSelection).toHaveBeenCalled()
  expect(host.switchToTopic).toHaveBeenCalledWith(16)
})

test.each(['mergeSelectedComments', 'branchSelectedComments'])('%p preserves selection on request errors', async action => {
  jest.spyOn(console, 'error').mockImplementation(() => {})
  fetch.mockResolvedValueOnce({ ok: false, json: async () => ({ error: 'rejected' }) })
  await host[action]()
  expect(alertDialog).toHaveBeenCalledWith('rejected')
  fetch.mockRejectedValueOnce(new Error('offline'))
  await host[action]()
  expect(alertDialog).toHaveBeenCalledTimes(2)
  expect(host.clearSelection).not.toHaveBeenCalled()
})

test('move opens one picker and refreshes the list after choosing a target', async () => {
  const open = jest.fn()
  host.application.getControllerForElementAndIdentifier = () => ({ open })
  const event = { currentTarget: document.createElement('button') }
  host.openMoveModal(event)
  host.openMoveModal(event)
  expect(open).toHaveBeenCalledTimes(1)
  const [, select, close] = open.mock.calls[0]
  fetch.mockResolvedValue({ ok: true, json: async () => ({}) })
  host.element.dataset.moveConfirmText = 'Move {count} to "{target}"?'
  select({ id: 8, label: "Q&A $& plan" })
  await new Promise(resolve => setTimeout(resolve, 0))
  expect(confirmDialog).toHaveBeenCalledWith('Move 2 to "Q&A $& plan"?')
  expect(JSON.parse(fetch.mock.calls[0][1].body)).toEqual({ comment_ids: ['11', '12'], target_creative_id: 8 })
  expect(host.clearSelection).toHaveBeenCalled()
  expect(host.loadInitialComments).toHaveBeenCalled()
  close()
  expect(host.movingComments).toBe(false)
  expect(host.notifySelectionChange).toHaveBeenCalledTimes(2)
})

test('missing destinations release the move guard', () => {
  jest.spyOn(console, 'error').mockImplementation(() => {})
  host.application.getControllerForElementAndIdentifier = () => null
  host.openMoveModal({})
  expect(host.movingComments).toBe(false)
  document.body.replaceChildren()
  host.openMoveModal({})
  expect(host.movingComments).toBe(false)
  host.selection.clear()
  host.openMoveModal({})
  expect(alertDialog).toHaveBeenCalled()
})

test('the bulk selector precedes the typing row and toggles all messages', async () => {
  const { updateSelectionActionBar } = await import('../comment_selection_actions')
  host.element.innerHTML = '<div id="typing-indicator-row"></div><input class="comment-select-checkbox">'
  host.listTarget = host.element
  host.selectCheckboxes = jest.fn()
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

test('a refused move is reported, keeps the selection and allows another try', async () => {
  host.element.dataset.moveErrorText = 'Unable to move'
  host.movingComments = true
  fetch.mockResolvedValue({ ok: false })
  host.moveSelectedComments({ id: 8, label: 'Plan' })
  await new Promise(resolve => setTimeout(resolve, 0))
  expect(alertDialog).toHaveBeenCalledWith('Unable to move')
  expect(host.clearSelection).not.toHaveBeenCalled()
  expect(host.movingComments).toBe(false)
})

test('cancelling the move confirmation sends nothing and keeps the selection', async () => {
  confirmDialog.mockResolvedValueOnce(false)
  host.movingComments = true
  await host.moveSelectedComments({ id: 8, label: 'Plan' })
  expect(confirmDialog).toHaveBeenCalledWith('Move 2 selected message(s) to "Plan"?')
  expect(fetch).not.toHaveBeenCalled()
  expect(host.clearSelection).not.toHaveBeenCalled()
  expect(host.movingComments).toBe(false)
})

test('a confirmed move sends the messages and source named when it was asked', async () => {
  let answer
  confirmDialog.mockReturnValueOnce(new Promise(resolve => { answer = resolve }))
  fetch.mockResolvedValue({ ok: true, json: async () => ({}) })
  const move = host.moveSelectedComments({ id: 8, label: 'Plan' })
  host.selection.add('13')
  host.creativeId = '70'
  answer(true)
  await move
  expect(fetch.mock.calls[0][0]).toBe('/creatives/7/comments/move')
  expect(JSON.parse(fetch.mock.calls[0][1].body).comment_ids).toEqual(['11', '12'])
})
