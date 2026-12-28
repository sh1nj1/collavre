/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const confirmDialog = jest.fn()
const alertDialog = jest.fn()
const copyTextToClipboard = jest.fn()
const loadChildren = jest.fn()
const renderCreativeTree = jest.fn()
const dispatchCreativeTreeUpdated = jest.fn()
jest.unstable_mockModule('../../../lib/utils/dialog', () => ({ confirmDialog, alertDialog }))
jest.unstable_mockModule('../../../utils/clipboard', () => ({ copyTextToClipboard }))
jest.unstable_mockModule('../../../lib/api/creatives', () => ({ default: { loadChildren } }))
jest.unstable_mockModule('../../../creatives/tree_renderer', () => ({ renderCreativeTree, dispatchCreativeTreeUpdated }))
const { default: ListController } = await import('../list_controller')

let host, row, button
const originalFetch = global.fetch
const settle = () => new Promise(resolve => setTimeout(resolve, 0))

beforeEach(() => {
  global.fetch = jest.fn()
  document.head.innerHTML = '<meta name="csrf-token" content="test">'
  document.body.innerHTML = '<div class="comment-item" id="comment_2"><button data-comment-id="2"></button></div>'
  row = document.getElementById('comment_2')
  button = row.querySelector('button')
  host = {
    __proto__: ListController.prototype,
    application: {}, popupController: null, formController: null,
    element: document.body, creativeId: 1, currentTopicId: 'a/b', resetToLatest: jest.fn(), loadInitialComments: jest.fn(),
  }
})

afterEach(() => {
  global.fetch = originalFetch
  document.body.replaceChildren()
  document.head.replaceChildren()
  jest.clearAllMocks()
  jest.restoreAllMocks()
  jest.useRealTimers()
})

test('copy uses the encoded topic or the server URL and replaces temporary feedback', async () => {
  jest.useFakeTimers()
  Object.assign(host.element.dataset, { copyLinkSuccessText: 'Copied', copyLinkErrorText: 'Failed' })
  copyTextToClipboard.mockResolvedValueOnce()
  host.copyCommentLink(button)
  await jest.advanceTimersByTimeAsync(20)
  expect(copyTextToClipboard).toHaveBeenCalledWith(location.origin + '/creatives/1?comment_id=2&topic_id=a%2Fb')
  expect(row.querySelector('.comment-copy-notice.visible').textContent).toBe('Copied')
  button.dataset.commentUrl = '/direct'
  copyTextToClipboard.mockRejectedValueOnce(new Error('denied'))
  host.copyCommentLink(button)
  await jest.advanceTimersByTimeAsync(20)
  expect(copyTextToClipboard).toHaveBeenCalledWith('/direct')
  expect(row.querySelectorAll('.comment-copy-notice')).toHaveLength(1)
  expect(row.textContent).toBe('Failed')
  await jest.advanceTimersByTimeAsync(2400)
  expect(row.querySelector('.comment-copy-notice')).toBeNull()
})

test('switch uses the topic controller when available and reloads otherwise', () => {
  const selectTopic = jest.fn()
  host.popupController = { topicsController: { selectTopic } }
  host.switchToTopic(3)
  expect(selectTopic).toHaveBeenCalledWith(3, { userInitiated: true })
  host.popupController = null
  host.switchToTopic(4)
  expect(host.currentTopicId).toBe(4)
  expect(host.resetToLatest).toHaveBeenCalledTimes(1)
})

test('conversion honors cancellation and refreshes the tree when no children container exists', async () => {
  const load = jest.fn()
  host.application.getControllerForElementAndIdentifier = () => ({ load })
  document.body.insertAdjacentHTML('beforeend', '<div id="creatives"></div>')
  confirmDialog.mockResolvedValueOnce(false).mockResolvedValueOnce(true)
  await host.convertComment(button)
  expect(fetch).not.toHaveBeenCalled()
  fetch.mockResolvedValue({ ok: true })
  await host.convertComment(button)
  await settle()
  expect(fetch).toHaveBeenCalledWith('/creatives/1/comments/2/convert', expect.objectContaining({ method: 'POST' }))
  expect(host.loadInitialComments).toHaveBeenCalled()
  expect(load).toHaveBeenCalled()
})

test('reloading children updates the correct container', async () => {
  row.id = 'creative-children-1'
  row.dataset.loadUrl = '/children'
  loadChildren.mockResolvedValue({ creatives: [{ id: 3 }] })
  await host.reloadCreativeChildren()
  expect(loadChildren).toHaveBeenCalledWith('/children')
  expect(renderCreativeTree).toHaveBeenCalledWith(row, [{ id: 3 }], { replace: false })
  expect(row.dataset.loaded).toBe('true')
  expect(dispatchCreativeTreeUpdated).toHaveBeenCalledWith(row)
})

test('editing passes content and privacy through to the composer', () => {
  host.formController = { startEditing: jest.fn() }
  Object.assign(button.dataset, { commentContent: 'Body', commentPrivate: 'true' })
  host.editComment(button)
  expect(host.formController.startEditing).toHaveBeenCalledWith({ id: '2', content: 'Body', private: true, notice: false })
})

test('the action editor restores the original controls and submits the edited JSON', async () => {
  row.innerHTML = '<div class="comment-action-json">{}</div><div class="comment-action-markdown"></div>' +
    '<button class="edit-comment-action-btn"></button><form class="comment-action-edit-form" data-comment-id="2">' +
    '<textarea class="comment-action-edit-textarea"></textarea><button class="save-comment-action-btn"></button></form>'
  const form = row.querySelector('form')
  const field = row.querySelector('textarea')
  host.openActionEditor(row)
  expect(document.activeElement).toBe(field)
  expect(field.value).toBe('{}')
  host.closeActionEditor(row)
  expect(form.style.display).toBe('none')
  expect(row.querySelector('.comment-action-json').style.display).toBe('')
  host.openActionEditor(row)
  field.value = '{"action":1}'
  fetch.mockResolvedValue({ ok: true, text: async () => '<div id="comment_2">Saved</div>' })
  host.updateCommentAction(form)
  await settle()
  expect(fetch.mock.calls[0][0]).toBe('/creatives/1/comments/2/update_action?topic_id=a%2Fb')
  expect(JSON.parse(fetch.mock.calls[0][1].body).comment.action).toBe(field.value)
  expect(document.getElementById('comment_2').textContent).toBe('Saved')
  expect(form.querySelector('button').disabled).toBe(false)
})

test('failed decisions restore the button and surface the server message', async () => {
  fetch.mockResolvedValue({ ok: false, json: async () => ({ error: 'not allowed' }) })
  host.decideComment(button, 'approve')
  expect(button.disabled).toBe(true)
  await settle()
  expect(button.disabled).toBe(false)
  expect(alertDialog).toHaveBeenCalledWith('not allowed')
})

test('a failed reload of the children keeps the ones on screen', async () => {
  const log = jest.spyOn(console, 'error').mockImplementation(() => {})
  row.id = 'creative-children-1'
  row.dataset.loadUrl = '/children'
  loadChildren.mockRejectedValue(new Error('500'))
  await host.reloadCreativeChildren()
  expect(renderCreativeTree).not.toHaveBeenCalled()
  expect(row.dataset.loaded).toBeUndefined()
  expect(log).toHaveBeenCalledTimes(1)
})

test.each([
  ['a refused', () => fetch.mockResolvedValue({ ok: false })],
  ['an unreachable', () => fetch.mockRejectedValue(new Error('offline'))],
])('%s conversion is reported', async (_label, fail) => {
  host.element.dataset.convertErrorText = 'Not converted'
  confirmDialog.mockResolvedValue(true)
  fail()
  await host.convertComment(button)
  await settle()
  expect(alertDialog).toHaveBeenCalledWith('Not converted')
  expect(host.loadInitialComments).not.toHaveBeenCalled()
  delete host.element.dataset.convertErrorText
})
