/**
 * @jest-environment jsdom
 */
import { Application } from '@hotwired/stimulus'
import { jest } from '@jest/globals'

const csrfFetch = jest.fn()
jest.unstable_mockModule('../../../lib/api/csrf_fetch', () => ({ default: csrfFetch, refreshCsrfToken: jest.fn() }))
const { default: Picker } = await import('../../inline_creative_picker_controller')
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
           data-comments--inbox-chat-labels-value='{"conflict":"Changed","failed":"Failed","continue":"Continue","preview":"Open","applied":"Added"}'>
        <h3 id="comments-popup-title">All items</h3>
        <div ${attr}="suggestions" hidden><div ${attr}="results"></div></div>
        <div ${attr}="panel" data-url="/conclusions"><details open>
          <div ${attr}="picker" data-controller="inline-creative-picker" data-link-creative-no-results-text="Nothing"
               data-action="focusout->inline-creative-picker#closeOnFocusOut">
            <input ${attr}="destination" data-inline-creative-picker-target="input" value="Policy"
                   data-action="focus->comments--inbox-chat#chooseDestination input->comments--inbox-chat#destinationChanged input->inline-creative-picker#_debouncedSearch">
            <ul data-inline-creative-picker-target="list" hidden></ul>
          </div>
          <textarea ${attr}="text" maxlength="1200">Confirmed</textarea>
          <button ${attr}="apply"></button><small ${attr}="length"></small>
          <div ${attr}="details"><div ${attr}="before"></div><div ${attr}="audience"></div></div><div ${attr}="error"></div>
        </details></div>
      </div>`
    app = Application.start()
    app.register('comments--inbox-chat', InboxChat)
    app.register('inline-creative-picker', Picker)
    await new Promise(resolve => setTimeout(resolve, 0))
    chat = app.getControllerForElementAndIdentifier(document.body.firstElementChild, 'comments--inbox-chat')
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

  test('replacing a message aborts its preview and recovers the inline card', async () => {
    const item = await openReview()
    chat.read = new AbortController()
    item.remove()
    await jest.advanceTimersByTimeAsync(0)
    expect(chat.read.signal.aborted).toBe(true)
    expect(chat.panelTarget.hidden).toBe(true)
    expect(chat.panelTarget.parentElement).toBe(chat.element)
  })

  test('a refresh never takes focus from the composer or a different field', async () => {
    const otherField = document.body.appendChild(document.createElement('textarea'))
    otherField.focus()
    const item = await openReview()
    expect(document.activeElement).toBe(otherField)
    item.removeAttribute('id')
    item.remove()
    await jest.advanceTimersByTimeAsync(0)
    expect(chat.panelTarget.hidden).toBe(true)
    expect(csrfFetch).not.toHaveBeenCalled()
  })

  test('a background refresh keeps edits on the original message and reconnects its button', async () => {
    csrfFetch.mockResolvedValueOnce(ok([]))
    const item = await openReview()
    chat.textTarget.value = 'During review'
    chat.destinationId = 31
    const updated = item.cloneNode(false)
    updated.innerHTML = '<button class="inbox-review"></button>'
    item.replaceWith(updated)
    await jest.advanceTimersByTimeAsync(0)
    expect(chat.panelTarget.parentElement).toBe(updated)
    expect(chat.sourceButton).toBe(updated.firstElementChild)
    expect(chat.textTarget.value).toBe('During review')
    expect(csrfFetch).toHaveBeenCalledTimes(1)
  })

  test('stale versions require fresh confirmation and preserve the edited text', async () => {
    chat.destinationId = 31
    chat.version = 'old'
    csrfFetch.mockResolvedValueOnce({ status: 409 })
    await chat.apply()
    expect(chat.errorTarget.textContent).toBe('Changed')
    expect(chat.destinationId).toBeNull()
    expect(chat.destinationTarget.value).toBe('')
    expect(chat.textTarget.value).toBe('Confirmed')
    expect(chat.applyTarget.disabled).toBe(true)
    expect(chat.detailsTarget.hidden).toBe(true)
    expect(chat.panelTarget.hidden).toBe(false)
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
    item.id = 'comment_42'
    item.dataset.creativeId = creativeId
    item.innerHTML = '<div data-comment-target="content"></div><button></button>'
    // jsdom has no layout, so innerText is not implemented.
    item.firstChild.innerText = ' Retry three times '
    chat.element.append(item)
    chat.panelTarget.hidden = true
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
    const item = document.body.appendChild(document.createElement('div'))
    item.className = 'comment-item'
    chat.sourceButton = item.appendChild(document.createElement('button'))
    chat.applied('31')
    expect(item.querySelector('a').getAttribute('href')).toBe('/collavre/creatives/31')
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
    expect(chat.panelTarget.hidden).toBe(true)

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

  test('reopening a collapsed review preserves edits', async () => {
    csrfFetch.mockResolvedValueOnce(ok([]))
    const item = await openReview()
    chat.textTarget.value = 'Keep this edit'
    item.querySelector('details').open = false
    chat.review({ currentTarget: item.querySelector('button') })
    expect(item.querySelector('details').open).toBe(true)
    expect(chat.textTarget.value).toBe('Keep this edit')
    expect(document.activeElement).toBe(chat.textTarget)
  })

  test('reviewing, previewing and applying adds only the confirmed conclusion', async () => {
    csrfFetch.mockResolvedValueOnce(ok([{ id: 31, title: 'Policy' }]))
    const item = await openReview()
    expect(chat.panelTarget.parentElement).toBe(item)
    expect(document.activeElement).toBe(chat.destinationTarget)
    expect(chat.textTarget.value).toBe('Retry three times')
    expect(csrfFetch.mock.calls[0][0]).toBe('/conclusions?search=')
    const row = chat.pickerTarget.querySelector('.link-result-item')
    expect(row.textContent).toBe('Policy · #31')
    expect(chat.applyTarget.disabled).toBe(true)

    csrfFetch.mockResolvedValueOnce(ok({ before: 'Old', audience: 'Team', version: 'v1' }))
    row.click()
    await jest.advanceTimersByTimeAsync(0)
    expect(chat.destinationId).toBe(31)
    expect(chat.destinationTarget.value).toBe('Policy · #31')
    chat.chooseDestination()
    expect(chat.destinationTarget.selectionStart).toBe(0)
    expect(chat.destinationTarget.selectionEnd).toBe(chat.destinationTarget.value.length)
    expect(chat.beforeTarget.textContent).toBe('Old')
    expect(chat.audienceTarget.textContent).toBe('Team')
    expect(chat.detailsTarget.hidden).toBe(false)
    expect(chat.applyTarget.disabled).toBe(false)

    const refetched = jest.fn()
    document.addEventListener('creative-sync:refetch', refetched, { once: true })
    const invalidated = jest.fn()
    document.addEventListener('workspace-tree:invalidate', invalidated, { once: true })
    csrfFetch.mockImplementationOnce(async () => {
      expect(chat.applyTarget.disabled).toBe(true)
      chat.cancel()
      expect(chat.panelTarget.hidden).toBe(false)
      return ok({})
    })
    await chat.apply()
    expect(csrfFetch).toHaveBeenLastCalledWith('/conclusions/31', expect.objectContaining({
      method: 'PATCH', body: JSON.stringify({ conclusion: 'Retry three times', version: 'v1' })
    }))
    expect(chat.panelTarget.hidden).toBe(true)
    expect(item.querySelector('button')).toBeNull()
    expect(item.querySelector('a').getAttribute('href')).toBe('/creatives/31')
    expect(item.querySelector('a').textContent).toBe('Added · Policy · #31')
    expect(invalidated).toHaveBeenCalledTimes(1)
    expect(refetched).toHaveBeenCalledTimes(1)
  })

  test('removing the popup stops pending work and closes the review', async () => {
    chat.suggest({ target: form.textareaTarget })
    chat.read = new AbortController()
    const { signal } = chat.read
    const { panelTarget } = chat
    chat.element.remove()
    await jest.advanceTimersByTimeAsync(600)
    expect(csrfFetch).not.toHaveBeenCalled()
    expect(signal.aborted).toBe(true)
    expect(panelTarget.hidden).toBe(true)
  })

  test('a popup without the suggestion panel or review ignores topic changes', () => {
    chat.element.replaceChildren()
    chat.topicChanged({ detail: { topicId: 9, mainTopicId: '9', isInbox: true } })
    expect(chat.element.hasAttribute('data-own-inbox')).toBe(false)
  })

  test('messages of another creative cannot be reviewed', async () => {
    await openReview('12')
    expect(chat.panelTarget.hidden).toBe(true)
    expect(csrfFetch).not.toHaveBeenCalled()
  })

  const changeDestination = text => {
    chat.destinationTarget.value = text
    chat.destinationTarget.dispatchEvent(new Event('input', { bubbles: true }))
  }

  test('searching hides stale choices immediately and reports no matches and failures', async () => {
    csrfFetch.mockResolvedValueOnce(ok([{ id: 31, title: 'Policy' }]))
    await openReview()
    expect(chat.pickerTarget.textContent).toContain('Policy')
    csrfFetch.mockResolvedValueOnce(ok([]))
    changeDestination(' a&b ')
    expect(chat.pickerTarget.textContent).not.toContain('Policy')
    await jest.advanceTimersByTimeAsync(310)
    expect(csrfFetch.mock.calls[1][0]).toBe('/conclusions?search=a%26b')
    expect(chat.pickerTarget.textContent).toContain('Nothing')
    csrfFetch.mockResolvedValueOnce({ ok: false })
    changeDestination('다')
    await jest.advanceTimersByTimeAsync(310)
    expect(chat.errorTarget.textContent).toBe('Failed')
  })

  test('an aborted read neither fills the preview nor reports an error', async () => {
    csrfFetch.mockImplementationOnce(async () => { chat.abortPreview(); return ok({ version: 'v1' }) })
    await chat.preview({ id: 31, label: 'Policy' })
    csrfFetch.mockImplementationOnce(async () => { chat.abortPreview(); throw new Error('aborted') })
    await chat.preview({ id: 31, label: 'Policy' })
    expect(chat.version).toBeNull()
    expect(chat.detailsTarget.hidden).toBe(true)
    expect(chat.errorTarget.textContent).toBe('')
  })

  test('changing the destination drops its version and ignores a late preview', async () => {
    let resolve
    csrfFetch.mockImplementationOnce(() => new Promise(done => { resolve = done }))
    const pending = chat.preview({ id: 31, label: 'Policy' })
    changeDestination('다른 문서')
    resolve(ok({ before: 'Stale', audience: 'Team', version: 'old' }))
    await pending
    expect(chat.destinationId).toBeNull()
    expect(chat.version).toBeNull()
    expect(chat.detailsTarget.hidden).toBe(true)
    expect(chat.applyTarget.disabled).toBe(true)
    expect(chat.destinationTarget.value).toBe('다른 문서')
    expect(csrfFetch).toHaveBeenCalledTimes(1)
  })

  test('blank or overlong conclusions cannot be applied and a failed save can be retried', async () => {
    chat.destinationId = 31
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
    expect(chat.panelTarget.hidden).toBe(false)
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

test('routed sends replace Main with exactly one selected destination', async () => {
  const { setRoute } = await import('../inbox_route')
  const body = new FormData()
  body.append('comment[topic_id]', '9')
  setRoute(body, { topic_id: 12, version: 'checked' })
  expect(body.getAll('comment[topic_id]')).toEqual(['12'])
  expect(body.get('inbox_version')).toBe('checked')
  expect(body.get('inbox_route')).toBe('1')
  setRoute(body, { title: 'Retry policy' })
  expect(body.has('comment[topic_id]')).toBe(false)
  expect(body.get('inbox_title')).toBe('Retry policy')
})
