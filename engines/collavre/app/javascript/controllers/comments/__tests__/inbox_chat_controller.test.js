/**
 * @jest-environment jsdom
 */
import { Application } from '@hotwired/stimulus'
import { jest } from '@jest/globals'

const csrfFetch = jest.fn()
jest.unstable_mockModule('../../../lib/api/csrf_fetch', () => ({ default: csrfFetch }))
const refreshRow = jest.fn()
jest.unstable_mockModule('../../../modules/creative_row_editor/tree_refresh', () => ({ refreshRow }))
const { default: InboxChat, draftKeywords } = await import('../inbox_chat_controller')

test('Korean particles, mentions and slash commands do not become search terms', () => {
  expect(draftKeywords('@Kollavy: 결제 재시도를 몇 번 할까?')).toEqual(['결제', '재시도', '할까'])
  expect(draftKeywords(' /secret password')).toEqual([])
  expect(draftKeywords('aa aa bb cc dd ee ff')).toEqual(['aa', 'bb', 'cc', 'dd', 'ee'])
})

describe('Inbox chat', () => {
  let app, chat, form
  beforeEach(async () => {
    const attr = 'data-comments--inbox-chat-target'
    document.body.innerHTML = `
      <div data-controller="comments--inbox-chat" data-creative-id="8" data-inbox-main-id="9"
           data-comments--attention-inbox-id-value="8" data-comments--inbox-chat-suggestions-value="/hints"
           data-comments--inbox-chat-labels-value='{"choose":"Pick","conflict":"Changed","failed":"Failed","none":"Nothing","continue":"Continue","preview":"Open","applied":"Added"}'>
        <h3 id="comments-popup-title">All items</h3>
        <div ${attr}="suggestions" hidden><div ${attr}="results"></div></div>
        <dialog ${attr}="dialog" data-url="/conclusions" open>
          <input ${attr}="query">
          <select ${attr}="destination"><option value="31">Policy</option></select>
          <textarea ${attr}="text" maxlength="1200">Confirmed</textarea>
          <button ${attr}="apply"></button><small ${attr}="length"></small>
          <div ${attr}="details"><div ${attr}="before"></div><div ${attr}="audience"></div></div><div ${attr}="error"></div>
        </dialog>
      </div>`
    app = Application.start()
    app.register('comments--inbox-chat', InboxChat)
    await new Promise(resolve => setTimeout(resolve, 0))
    chat = app.getControllerForElementAndIdentifier(document.body.firstElementChild, 'comments--inbox-chat')
    chat.dialogTarget.close = jest.fn()
    form = {
      canComment: true, currentTopicId: '9', privateCheckboxTarget: {}, _reviewStore: {},
      quotedCommentIdTarget: {}, currentImageFiles: () => [], textareaTarget: { value: 'payment' },
    }
    Object.defineProperty(chat, 'form', { value: form })
    jest.useFakeTimers()
  })

  afterEach(() => {
    app.stop()
    document.body.replaceChildren()
    jest.useRealTimers()
    csrfFetch.mockReset()
    refreshRow.mockReset()
  })

  test('skip private messages, attachments, edits and other topics', async () => {
    for (const patch of [
      { privateCheckboxTarget: { checked: true } }, { currentImageFiles: () => ['image'] },
      { editingId: 3 }, { currentTopicId: '11' }, { quotedCommentIdTarget: { value: '13' } },
      { sending: true }, { _reviewStore: { holdsReview: true } }
    ]) {
      const previous = { ...form }
      Object.assign(form, patch)
      chat.suggest({ target: form.textareaTarget })
      await jest.advanceTimersByTimeAsync(550)
      Object.assign(form, previous)
    }
    expect(csrfFetch).not.toHaveBeenCalled()
  })

  test('dismissal and navigation discard delayed replies without replacing the draft', async () => {
    let finish
    csrfFetch.mockImplementationOnce(() => new Promise(resolve => { finish = resolve }))
    chat.suggest({ target: form.textareaTarget })
    await jest.advanceTimersByTimeAsync(510)
    expect(csrfFetch).toHaveBeenCalledWith('/hints', expect.objectContaining({
      method: 'POST', body: JSON.stringify({ search_tokens: ['payment'] })
    }))
    chat.dismiss()
    finish({ ok: true, json: () => [{ topic_id: 10, title: 'Stale' }] })
    chat.suggest({ target: form.textareaTarget })
    await jest.advanceTimersByTimeAsync(600)
    expect(csrfFetch).toHaveBeenCalledTimes(1)
    expect(chat.suggestionsTarget.hidden).toBe(true)
    expect(form.textareaTarget.value).toBe('payment')
  })

  test('a queued close from the previous dialog does not cancel a fresh preview', () => {
    chat.read = new AbortController()
    chat.closed(new Event('close'))
    expect(chat.read.signal.aborted).toBe(false)
    chat.dialogTarget.removeAttribute('open')
    chat.closed(new Event('close'))
    expect(chat.read.signal.aborted).toBe(true)
  })

  test('stale versions require fresh confirmation and preserve the edited text', async () => {
    chat.version = 'old'
    csrfFetch.mockResolvedValueOnce({ status: 409 })
    await chat.apply()
    expect(chat.errorTarget.textContent).toBe('Changed')
    expect(chat.textTarget.value).toBe('Confirmed')
    expect(chat.applyTarget.disabled).toBe(true)
    expect(chat.detailsTarget.hidden).toBe(true)
    expect(chat.dialogTarget.close).not.toHaveBeenCalled()
  })

  const ok = body => ({ ok: true, status: 200, json: async () => body })
  const type = async (text = form.textareaTarget.value) => {
    form.textareaTarget.value = text
    chat.suggest({ target: form.textareaTarget })
    await jest.advanceTimersByTimeAsync(510)
  }
  const stubTopics = topics => {
    const controller = { topics, selectTopic: jest.fn() }
    Object.defineProperty(chat, 'topics', { value: controller })
    form.focusTextarea = jest.fn()
    return controller
  }
  const openReview = async (creativeId = '8') => {
    const item = document.createElement('div')
    item.className = 'comment-item'
    item.dataset.creativeId = creativeId
    item.innerHTML = '<div data-comment-target="content"></div><button></button>'
    // jsdom has no layout, so innerText is not implemented.
    item.firstChild.innerText = ' Retry three times '
    document.body.append(item)
    chat.dialogTarget.showModal = jest.fn()
    chat.review({ currentTarget: item.lastChild })
    await jest.advanceTimersByTimeAsync(0)
    return item
  }

  test('suggestions show topics to continue and creatives to open, as plain text', async () => {
    csrfFetch.mockResolvedValueOnce(ok([
      { topic_id: 10, title: '<b>Retry</b>', date: '2026-12-01', excerpt: 'Three times' },
      { creative_id: 31, title: 'Policy' }
    ]))
    const topics = stubTopics([{ id: 10 }])
    await type()
    const [topic, creative] = chat.resultsTarget.children
    expect(chat.suggestionsTarget.hidden).toBe(false)
    expect(topic.querySelector('strong').textContent).toBe('# <b>Retry</b>')
    expect(topic.querySelector('small').textContent).toBe('2026-12-01 · Three times')
    expect(creative.querySelector('strong').textContent).toBe('Policy')
    expect(creative.querySelector('a').getAttribute('href')).toBe('/creatives/31')
    expect(creative.querySelector('a').textContent).toBe('Open')

    topic.querySelector('button').click()
    expect(topics.selectTopic).toHaveBeenCalledWith('10', { userInitiated: true })
    expect(form.focusTextarea).toHaveBeenCalledWith({ explicit: true })
    expect(form.textareaTarget.value).toBe('payment')
    expect(chat.suggestionsTarget.hidden).toBe(true)
  })

  test('creative links stay inside an engine mounted under a subpath', async () => {
    document.body.insertAdjacentHTML('beforeend', '<div id="creative-workspace-content" data-collavre-mount-path="/collavre"></div>')
    csrfFetch.mockResolvedValueOnce(ok([{ creative_id: 31, title: 'Policy' }]))
    await type()
    expect(chat.resultsTarget.querySelector('a').getAttribute('href')).toBe('/collavre/creatives/31')
    chat.sourceButton = document.body.appendChild(document.createElement('button'))
    chat.applied('31')
    expect(document.body.lastElementChild.getAttribute('href')).toBe('/collavre/creatives/31')
  })

  test('missing or read-only topics cannot be continued', () => {
    const topics = stubTopics([{ id: 10, read_only: true }])
    chat.resume(10)
    chat.resume(11)
    expect(topics.selectTopic).not.toHaveBeenCalled()
  })

  test('failed, empty and outdated lookups leave the panel closed', async () => {
    csrfFetch.mockResolvedValueOnce({ ok: false })
    await type()
    csrfFetch.mockRejectedValueOnce(new Error('offline'))
    await type()
    csrfFetch.mockResolvedValueOnce(ok([]))
    await type()
    csrfFetch.mockImplementationOnce(async () => {
      form.textareaTarget.value = 'something else'
      return ok([{ topic_id: 10, title: 'Stale' }])
    })
    await type()
    expect(csrfFetch).toHaveBeenCalledTimes(4)
    expect(chat.resultsTarget.childElementCount).toBe(0)
    expect(chat.suggestionsTarget.hidden).toBe(true)
  })

  test('clearing the draft enables suggestions again after dismissal', async () => {
    chat.dismiss()
    await type('')
    csrfFetch.mockResolvedValueOnce(ok([]))
    await type('payment')
    expect(csrfFetch).toHaveBeenCalledTimes(1)
  })

  test('Needs attention, another inbox and text without keywords do not search', async () => {
    chat.element.classList.add('attention-active')
    await type()
    chat.element.classList.remove('attention-active')
    chat.element.dataset.creativeId = '12'
    await type()
    chat.element.dataset.creativeId = '8'
    await type('/help')
    expect(csrfFetch).not.toHaveBeenCalled()
  })

  test('leaving Main turns the All items chat into the regular Inbox', () => {
    const syncDockedUI = jest.fn()
    jest.spyOn(app, 'getControllerForElementAndIdentifier').mockReturnValue({ syncDockedUI })
    const { element } = chat
    const title = element.querySelector('#comments-popup-title')
    element.setAttribute('data-all-items', '')
    chat.topicChanged({ detail: { topicId: 9, mainTopicId: '9', isInbox: true } })
    chat.topicChanged({ detail: { topicId: 10, isInbox: false } })
    expect(element.hasAttribute('data-all-items')).toBe(true)
    expect(element.hasAttribute('data-own-inbox')).toBe(true)

    document.body.insertAdjacentHTML('beforeend', '<button class="inbox-menu-btn" data-creative-snippet="Inbox"></button>')
    chat.topicChanged({ detail: { topicId: 10, mainTopicId: '9', isInbox: true, userInitiated: true } })
    expect(element.hasAttribute('data-all-items')).toBe(false)
    expect(title.textContent).toBe('Inbox')
    expect(syncDockedUI).toHaveBeenCalledTimes(1)
    expect(chat.dialogTarget.close).toHaveBeenCalled()

    document.querySelector('.inbox-menu-btn').remove()
    element.setAttribute('data-all-items', '')
    chat.topicChanged({ detail: { topicId: 10, mainTopicId: '9', isInbox: true } })
    expect(title.textContent).toBe('')
  })

  test('a recreated Main keeps All items open and takes over suggestions', async () => {
    const { element } = chat
    element.setAttribute('data-all-items', '')
    // Deleting a reserved topic first reports no Main, then its replacement.
    chat.topicChanged({ detail: { topicId: '', mainTopicId: null, isInbox: true } })
    expect(element.dataset.inboxMainId).toBe('9')
    chat.topicChanged({ detail: { topicId: '21', mainTopicId: '21', isInbox: true } })
    expect(element.hasAttribute('data-all-items')).toBe(true)
    expect(element.dataset.inboxMainId).toBe('21')

    form.currentTopicId = '21'
    csrfFetch.mockResolvedValueOnce(ok([]))
    await type()
    expect(csrfFetch).toHaveBeenCalledTimes(1)
  })

  test('the Main topic of another creative is never cached', () => {
    chat.element.dataset.creativeId = '12'
    chat.topicChanged({ detail: { topicId: '40', mainTopicId: '40', isInbox: false } })
    expect(chat.element.dataset.inboxMainId).toBe('9')
  })

  test('reviewing, previewing and applying adds only the confirmed conclusion', async () => {
    csrfFetch.mockResolvedValueOnce(ok([{ id: 31, title: 'Policy' }]))
    const item = await openReview()
    expect(chat.dialogTarget.showModal).toHaveBeenCalledTimes(1)
    expect(chat.textTarget.value).toBe('Retry three times')
    expect(csrfFetch.mock.calls[0][0]).toBe('/conclusions?search=')
    expect([...chat.destinationTarget.options].map(option => option.text)).toEqual(['Pick', 'Policy · #31'])
    expect(chat.applyTarget.disabled).toBe(true)

    chat.destinationTarget.value = '31'
    csrfFetch.mockResolvedValueOnce(ok({ before: 'Old', audience: 'Team', version: 'v1' }))
    await chat.preview()
    expect(chat.beforeTarget.textContent).toBe('Old')
    expect(chat.audienceTarget.textContent).toBe('Team')
    expect(chat.detailsTarget.hidden).toBe(false)
    expect(chat.applyTarget.disabled).toBe(false)

    const invalidated = jest.fn()
    document.addEventListener('workspace-tree:invalidate', invalidated, { once: true })
    csrfFetch.mockImplementationOnce(async () => {
      // A second click or Escape while saving must not interrupt the request.
      const cancel = new Event('cancel', { cancelable: true })
      chat.preventCancelWhileSaving(cancel)
      expect(cancel.defaultPrevented).toBe(true)
      expect(chat.applyTarget.disabled).toBe(true)
      chat.cancel()
      expect(chat.dialogTarget.close).not.toHaveBeenCalled()
      return ok({})
    })
    await chat.apply()
    expect(csrfFetch).toHaveBeenLastCalledWith('/conclusions/31', expect.objectContaining({
      method: 'PATCH', body: JSON.stringify({ conclusion: 'Retry three times', version: 'v1' })
    }))
    expect(chat.dialogTarget.close).toHaveBeenCalledTimes(1)
    expect(item.querySelector('button')).toBeNull()
    expect(item.querySelector('a').getAttribute('href')).toBe('/creatives/31')
    expect(item.querySelector('a').textContent).toBe('Added · Policy · #31')
    expect(invalidated).toHaveBeenCalledTimes(1)
    expect(refreshRow).toHaveBeenCalledTimes(1)
    const cancel = new Event('cancel', { cancelable: true })
    chat.preventCancelWhileSaving(cancel)
    expect(cancel.defaultPrevented).toBe(false)
  })

  test('removing the popup stops pending work and closes the review', async () => {
    chat.suggest({ target: form.textareaTarget })
    chat.read = new AbortController()
    const { signal } = chat.read
    const { dialogTarget } = chat
    chat.element.remove()
    await jest.advanceTimersByTimeAsync(600)
    expect(csrfFetch).not.toHaveBeenCalled()
    expect(signal.aborted).toBe(true)
    expect(dialogTarget.close).toHaveBeenCalledTimes(1)
  })

  test('a popup without the suggestion panel or dialog ignores topic changes', () => {
    chat.element.replaceChildren()
    chat.topicChanged({ detail: { topicId: 9, mainTopicId: '9', isInbox: true } })
    expect(chat.element.hasAttribute('data-own-inbox')).toBe(false)
  })

  test('messages of another creative cannot be reviewed', async () => {
    await openReview('12')
    expect(chat.dialogTarget.showModal).not.toHaveBeenCalled()
    expect(csrfFetch).not.toHaveBeenCalled()
  })

  test('searching reports no matches and failures', async () => {
    chat.queryTarget.value = ' a&b '
    csrfFetch.mockResolvedValueOnce(ok([]))
    chat.search()
    await jest.advanceTimersByTimeAsync(310)
    expect(csrfFetch.mock.calls[0][0]).toBe('/conclusions?search=a%26b')
    expect(chat.destinationTarget.options[0].text).toBe('Nothing')

    csrfFetch.mockResolvedValueOnce({ ok: false })
    chat.search()
    await jest.advanceTimersByTimeAsync(310)
    expect(chat.errorTarget.textContent).toBe('Failed')
  })

  test('an aborted read neither fills the preview nor reports an error', async () => {
    csrfFetch.mockImplementationOnce(async () => { chat.closed(); return ok({ version: 'v1' }) })
    await chat.preview()
    csrfFetch.mockImplementationOnce(async () => { chat.closed(); throw new Error('aborted') })
    await chat.preview()
    expect(chat.version).toBeNull()
    expect(chat.detailsTarget.hidden).toBe(true)
    expect(chat.errorTarget.textContent).toBe('')
  })

  test('clearing the destination hides the preview without a request', async () => {
    chat.destinationTarget.replaceChildren(new Option('Pick', ''))
    await chat.preview()
    expect(csrfFetch).not.toHaveBeenCalled()
    expect(chat.detailsTarget.hidden).toBe(true)
  })

  test('blank or overlong conclusions cannot be applied and a failed save can be retried', async () => {
    chat.version = 'v1'
    chat.textTarget.value = 'x'.repeat(1201)
    chat.validate()
    expect(chat.lengthTarget.hidden).toBe(false)
    await chat.apply()
    chat.textTarget.value = '  '
    chat.validate()
    await chat.apply()
    expect(csrfFetch).not.toHaveBeenCalled()

    chat.textTarget.value = 'Confirmed'
    chat.validate()
    csrfFetch.mockResolvedValueOnce({ ok: false, status: 500 })
    await chat.apply()
    expect(chat.errorTarget.textContent).toBe('Failed')
    expect(chat.applyTarget.disabled).toBe(false)
    expect(chat.dialogTarget.close).not.toHaveBeenCalled()
  })
})

test('the form and topics come from the controllers on the same popup', () => {
  const lookup = jest.fn((element, name) => name)
  const host = Object.create(InboxChat.prototype, {
    application: { value: { getControllerForElementAndIdentifier: lookup } }, element: { value: 'popup' }
  })
  expect([host.form, host.topics]).toEqual(['comments--form', 'comments--topics'])
  expect(lookup).toHaveBeenCalledWith('popup', 'comments--form')
})
