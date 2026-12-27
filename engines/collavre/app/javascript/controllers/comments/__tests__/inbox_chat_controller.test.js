/**
 * @jest-environment jsdom
 */
import { Application } from '@hotwired/stimulus'
import { jest } from '@jest/globals'

const csrfFetch = jest.fn()
jest.unstable_mockModule('../../../lib/api/csrf_fetch', () => ({ default: csrfFetch }))
jest.unstable_mockModule('../../../modules/creative_row_editor/tree_refresh', () => ({ refreshRow: jest.fn() }))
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
           data-comments--inbox-chat-labels-value='{"choose":"Pick","conflict":"Changed","failed":"Failed"}'>
        <div ${attr}="suggestions" hidden><div ${attr}="results"></div></div>
        <dialog ${attr}="dialog" data-url="/conclusions" open>
          <select ${attr}="destination"><option value="31">Policy</option></select>
          <textarea ${attr}="text" maxlength="1200">Confirmed</textarea>
          <button ${attr}="apply"></button><small ${attr}="length"></small>
          <div ${attr}="details"></div><div ${attr}="error"></div>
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
})
