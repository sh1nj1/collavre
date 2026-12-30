/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'

const csrfFetch = jest.fn()
const alertDialog = jest.fn()
const selectCreatedTopic = jest.fn()
const send = jest.fn()
const buildCommentRequest = jest.fn(() => send)
jest.unstable_mockModule('../../../lib/api/csrf_fetch', () => ({ default: csrfFetch, refreshCsrfToken: jest.fn() }))
jest.unstable_mockModule('../../../lib/utils/dialog', () => ({ alertDialog, confirmDialog: jest.fn() }))
jest.unstable_mockModule('../topics/topic_creation_actions', () => ({ selectCreatedTopic }))
jest.unstable_mockModule('../comment_form_request', () => ({ buildCommentRequest }))
const { finishConversation, interceptMain, openRoute, questionRoute, routedRequest, routeMessage, showDestination } =
  await import('../inbox_route')
const { default: InboxChat } = await import('../inbox_chat_controller')

const labels = Object.fromEntries(['finding', 'cancel', 'choose', 'finish', 'title', 'new_topic', 'category', 'general',
  'whole', 'summary', 'transfer', 'continue', 'store', 'start', 'send', 'audience', 'conflict'].map(key => [key, key]))
const reply = (body, ok = true) => ({ ok, json: async () => body })
const flush = () => new Promise(resolve => setTimeout(resolve, 0))
const dialog = () => document.querySelector('dialog')
const click = label => [...dialog().querySelectorAll('button')].find(item => item.firstChild.textContent === label).click()
const sent = index => JSON.parse(csrfFetch.mock.calls[index][1].body)
const inputs = () => dialog().querySelectorAll('input')

let chat, form
beforeEach(() => {
  document.body.innerHTML = '<div id="popup" data-inbox-main-id="9"></div>'
  // jsdom does not implement modal dialogs. Browsers queue the close event.
  HTMLDialogElement.prototype.showModal = function () { this.open = true }
  HTMLDialogElement.prototype.close = function () {
    if (!this.open) return
    this.open = false
    setTimeout(() => this.dispatchEvent(new Event('close')), 0)
  }
  window.confirm = jest.fn(() => true)
  const element = document.getElementById('popup')
  form = {
    element, creativeId: '8', currentTopicId: '9', textareaTarget: { value: 'Retry payments' },
    privateCheckboxTarget: { checked: false }, quotedCommentIdTarget: { value: '' }, handleSend: jest.fn(),
    application: { getControllerForElementAndIdentifier: (_, name) => name === 'comments--inbox-chat' ? chat : name }
  }
  chat = { element, form, labelsValue: labels, ownInbox: true, hide: jest.fn() }
  chat.route = (text, restricted) => routeMessage(chat, ['payments'], text, restricted)
})

afterEach(() => { [csrfFetch, alertDialog, selectCreatedTopic, send, buildCommentRequest].forEach(mock => mock.mockReset()) })
beforeEach(() => buildCommentRequest.mockImplementation(() => send))

describe('sending from Main', () => {
  test('a chosen match confirms its audience and names one destination', async () => {
    csrfFetch.mockResolvedValueOnce(reply({ matches: [
      { creative_id: 31, creative: 'Policy', topic_id: 12, title: 'Retries', reason: 'Same subject', audience: 'Team', version: 'v1' },
      { creative_id: 32, creative: 'Billing', excerpt: 'Invoices' }
    ] }))
    const choice = routeMessage(chat, ['payments'], 'Retry payments')
    expect(dialog().className).toContain('inbox-route-loading')
    await flush()
    expect(csrfFetch.mock.calls[0]).toEqual(['/inbox_routes', expect.objectContaining({ method: 'POST' })])
    expect(sent(0)).toEqual({ message_text: 'Retry payments', search_tokens: ['payments'] })
    expect(dialog().textContent).toContain('Policy › # Retries')
    expect(dialog().textContent).toContain('Invoices')
    window.confirm.mockReturnValueOnce(false)
    click('continue')
    expect(dialog().open).toBe(true)
    click('continue')
    expect(window.confirm).toHaveBeenLastCalledWith('send\nPolicy\nRetries\naudience · Team')
    expect(await choice).toEqual(expect.objectContaining({ creative_id: 31, topic_id: 12, version: 'v1' }))
    await flush()
    expect(dialog()).toBeNull()
  })

  test('casual text without matches starts a topic without asking', async () => {
    csrfFetch.mockResolvedValueOnce(reply({ matches: [], casual: true, title: 'HTTP 429' }))
    expect(await routeMessage(chat, [], 'Retry payments')).toEqual({ title: 'HTTP 429' })
  })

  test('failed advice still offers a new topic, and cancelling keeps the draft', async () => {
    csrfFetch.mockResolvedValueOnce({ ok: false, json: async () => { throw new Error('html') } })
    const started = routeMessage(chat, [], 'Retry payments')
    await flush()
    expect(inputs()[0].value).toBe('Retry payments')
    inputs()[0].value = ' '
    click('start')
    expect(await started).toEqual(expect.objectContaining({ title: 'new_topic', creative_id: undefined }))
    expect(window.confirm).not.toHaveBeenCalled()

    const cancelled = routeMessage(chat, [], 'Retry payments', true)
    await flush()
    expect(csrfFetch).toHaveBeenCalledTimes(1)
    click('cancel')
    expect(await cancelled).toBeNull()
  })

  test('cancelling the lookup or changing the draft discards the advice', async () => {
    csrfFetch.mockImplementationOnce((_, { signal }) => new Promise((_resolve, reject) => {
      signal.addEventListener('abort', () => reject(new Error('aborted')))
    }))
    const cancelled = routeMessage(chat, [], 'Retry payments')
    click('cancel')
    expect(await cancelled).toBeUndefined()
    expect(csrfFetch.mock.calls[0][1].signal.aborted).toBe(true)
    expect(dialog()).toBeNull()

    csrfFetch.mockResolvedValueOnce(reply({ matches: [] }))
    expect(await routeMessage(chat, [], 'An older draft')).toBeUndefined()
  })
})

describe('intercepting the composer', () => {
  test('only the Main topic of the own inbox is routed', () => {
    form.currentTopicId = '11'
    expect(interceptMain(form, {})).toBe(false)
    expect(questionRoute(form)).toBeUndefined()
    form.currentTopicId = '9'
    expect(questionRoute(form)).toEqual({ title: 'new_topic' })
    form.editingId = 3
    expect(interceptMain(form, {})).toBe(false)
  })

  test('a repeated submit waits for the first choice', async () => {
    const route = { title: 'Retry policy' }
    chat.route = jest.fn(async () => route)
    const event = {}
    expect(interceptMain(form, event, false)).toBe(true)
    expect(interceptMain(form, event, false)).toBe(true)
    await flush()
    expect(chat.route).toHaveBeenCalledTimes(1)
    expect(chat.route).toHaveBeenCalledWith('Retry payments', false)
    expect(form.handleSend).toHaveBeenCalledWith(event, route)
    expect(form.routing).toBe(false)
  })

  test('private and quoted messages stay out of the advice request', async () => {
    chat.route = jest.fn(async () => null)
    form.privateCheckboxTarget.checked = true
    interceptMain(form, {}, false)
    await flush()
    form.privateCheckboxTarget.checked = false
    interceptMain(form, {}, true)
    await flush()
    expect(chat.route.mock.calls.map(call => call[1])).toEqual([true, true])
  })

  test('a cancelled command submission reports failure', async () => {
    chat.route = jest.fn(async () => null)
    const settled = jest.fn()
    form.element.addEventListener('comments--form:submit-settled', settled)
    interceptMain(form, { commandSubmissionId: 's1' }, false)
    await flush()
    expect(settled.mock.calls[0][0].detail).toEqual({ submissionId: 's1', failed: true })
    expect(form.handleSend).not.toHaveBeenCalled()
  })
})

describe('opening the destination', () => {
  test('a routed request learns the created topic from the response', async () => {
    const response = { ok: true, headers: new Headers({ 'X-Inbox-Topic': '44' }) }
    send.mockResolvedValue(response)
    const route = { creative_id: 31, title: 'Retry policy' }
    const body = new FormData()
    expect(await routedRequest(form, body, null, route)()).toBe(response)
    expect(buildCommentRequest).toHaveBeenCalledWith(31, body, null)
    expect(body.get('inbox_title')).toBe('Retry policy')
    expect(route.topic_id).toBe('44')

    const refused = { title: 'Again' }
    send.mockResolvedValue({ ok: false })
    await routedRequest(form, body, null, refused)()
    expect(refused.topic_id).toBeUndefined()
    expect(routedRequest(form, body, 5)).toBe(send)
    expect(buildCommentRequest).toHaveBeenLastCalledWith('8', body, 5)
  })

  test('a topic of the open creative is selected in place', () => {
    openRoute(form, {})
    expect(selectCreatedTopic).not.toHaveBeenCalled()
    showDestination(form, { topic_id: 44 })
    expect(selectCreatedTopic).toHaveBeenCalledWith('comments--topics', '44')
    chat.ownInbox = false
    showDestination(form, { topic_id: 45 })
    expect(selectCreatedTopic).toHaveBeenCalledTimes(1)
  })

  test('a topic of another creative navigates to it', () => {
    // jsdom reports navigation as an unimplemented feature instead of leaving the page.
    const error = jest.spyOn(console, 'error').mockImplementation(() => {})
    openRoute(form, { creative_id: 31, topic_id: 44 })
    expect(selectCreatedTopic).not.toHaveBeenCalled()
    expect(error).toHaveBeenCalledTimes(1)
    error.mockRestore()
  })
})

describe('finishing a conversation', () => {
  beforeEach(() => { form.currentTopicId = '11' })

  test('storing sends the reviewed labels and returns to Main', async () => {
    csrfFetch.mockResolvedValueOnce(reply({ title: 'HTTP 429', category: 'Development', revision: 'r1', matches: [] }))
    csrfFetch.mockResolvedValueOnce(reply({ topic_id: 11, creative_id: 50 }))
    const done = finishConversation(chat)
    finishConversation(chat)
    await flush()
    expect(sent(0)).toEqual({ source_id: '11' })
    click('store')
    await done
    expect(csrfFetch).toHaveBeenCalledTimes(2)
    expect(csrfFetch.mock.calls[1]).toEqual(['/inbox_routes/11', expect.objectContaining({ method: 'PATCH' })])
    expect(sent(1)).toEqual({ title: 'HTTP 429', category: 'Development', revision: 'r1' })
    expect(selectCreatedTopic).toHaveBeenCalledWith('comments--topics', '9')
    expect(chat.finishing).toBe(false)
  })

  test('copying requires a summary and opens the destination', async () => {
    csrfFetch.mockResolvedValueOnce(reply({ title: 'Decision', summary_fallback: 'Three times', revision: 'r1',
      matches: [{ creative_id: 8, creative: 'Inbox', topic_id: 12, title: 'Retries', version: 'v1' }] }))
    csrfFetch.mockResolvedValueOnce(reply({ creative_id: 8, topic_id: 12 }))
    const done = finishConversation(chat)
    await flush()
    const mode = dialog().querySelector('select')
    const summary = dialog().querySelector('textarea')
    expect(summary.parentElement.hidden).toBe(true)
    mode.value = 'summary'
    mode.dispatchEvent(new Event('change'))
    expect(summary.parentElement.hidden).toBe(false)
    summary.value = ' '
    click('continue')
    expect(dialog().open).toBe(true)
    summary.value = ' Three times '
    click('continue')
    await done
    expect(window.confirm).toHaveBeenCalledWith('summary\nInbox\nRetries')
    expect(sent(1)).toEqual(expect.objectContaining({ creative_id: 8, topic_id: 12, version: 'v1', summary: 'Three times' }))
    expect(selectCreatedTopic).toHaveBeenCalledWith('comments--topics', '12')
  })

  test('cancelling, switching topics or losing the inbox moves nothing', async () => {
    csrfFetch.mockResolvedValue(reply({ matches: [] }))
    const cancelled = finishConversation(chat)
    await flush()
    click('cancel')
    await cancelled
    const switched = finishConversation(chat)
    form.currentTopicId = '12'
    await switched
    expect(csrfFetch).toHaveBeenCalledTimes(2)
    chat.ownInbox = false
    await finishConversation(chat)
    expect(csrfFetch).toHaveBeenCalledTimes(2)
    expect(selectCreatedTopic).not.toHaveBeenCalled()
  })

  test('refusals are reported and the conversation can be finished again', async () => {
    csrfFetch.mockResolvedValueOnce(reply({ error: 'Changed meanwhile' }, false))
    await finishConversation(chat)
    expect(alertDialog).toHaveBeenLastCalledWith('Changed meanwhile')
    csrfFetch.mockResolvedValueOnce(reply({}, false))
    await finishConversation(chat)
    expect(alertDialog).toHaveBeenLastCalledWith('conflict')
    expect(chat.finishing).toBe(false)
  })
})

test('the controller offers finishing only for ordinary inbox topics and delegates routing', async () => {
  const controller = Object.create(InboxChat.prototype, {
    ownInbox: { value: true }, hasFinishTarget: { value: true }, finishTarget: { value: {} },
    form: { value: form }, element: { value: form.element }, labelsValue: { value: labels }, hide: { value: jest.fn() },
    topics: { value: { topics: [{ id: 9 }, { id: 10 }, { id: 11 }, { id: 12, parent_topic_id: 11 },
      { id: 13, agent_locked: true }], archivedTopics: [{ id: 14 }] } }
  })
  const hidden = detail => {
    controller.updateFinish({ mainTopicId: 9, systemTopicId: 10, ...detail })
    return controller.finishTarget.hidden
  }
  expect([{ topicId: 11 }, { topicId: 9 }, { topicId: 10 }, { topicId: 11, readOnly: true }, {}].map(hidden))
    .toEqual([false, true, true, true, true])
  // Sub-topics, agent sessions and archived topics cannot be organized.
  expect([12, 13, 14].map(topicId => hidden({ topicId }))).toEqual([true, true, true])
  csrfFetch.mockResolvedValueOnce(reply({ matches: [], casual: true, title: 'Payments' }))
  expect(await controller.route('Retry payments')).toEqual({ title: 'Payments' })
  expect(sent(0).search_tokens).toEqual(['Retry', 'payments'])
  csrfFetch.mockResolvedValueOnce(reply({ error: 'Gone' }, false))
  await controller.finishConversation()
  expect(alertDialog).toHaveBeenCalledWith('Gone')
})
