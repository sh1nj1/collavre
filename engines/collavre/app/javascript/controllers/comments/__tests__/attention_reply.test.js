/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'
const alertDialog = jest.fn()
jest.unstable_mockModule('../../../lib/utils/dialog', () => ({ alertDialog, confirmDialog: jest.fn(), promptDialog: jest.fn() }))
import { Application } from '@hotwired/stimulus'
const { default: FormController } = await import('../form_controller')
import { appendCommentDestination, parseCommentRequestResponse } from '../comment_form_request'
const { beginAttentionReply, endAttentionReply } = await import('../attention_reply')

const T = 'data-comments--form-target'
const FIXTURE = `
  <div id="comments-popup" data-controller="comments--form" data-chat-input-hint="Type a message"
       data-inbox-reply-button="Reply">
    <div id="comments-list"><div class="comment-item" data-comment-id="90"><div class="comment-content">Latest notice</div></div></div>
    <form ${T}="form">
      <input type="hidden" name="comment[quoted_comment_id]" ${T}="quotedCommentId" value="" />
      <input type="hidden" name="comment[quoted_text]" ${T}="quotedText" value="" />
      <div ${T}="quoteIndicator" style="display:none;">
        <span ${T}="quoteIndicatorText"></span>
        <button type="button" ${T}="quoteCancelButton" data-action="click->comments--form#cancelQuote">x</button>
      </div>
      <div ${T}="reviewQuotesContainer" style="display:none;"></div>
      <textarea name="comment[content]" ${T}="textarea"></textarea>
      <input type="checkbox" ${T}="privateCheckbox" />
      <button type="submit" ${T}="submit">Send</button>
      <button ${T}="cancel" style="display:none;">Cancel</button>
      <button ${T}="searchButton">Search</button>
      <button ${T}="voiceButton">Voice</button>
      <input type="file" ${T}="imageInput" />
      <button ${T}="imageButton">Image</button>
      <div ${T}="attachmentList"></div>
    </form>
  </div>`

const TARGET = { alarmId: 41, topicId: 12, label: '↩ Astra · Nine or three?', placeholder: 'Answer here' }
const tick = () => new Promise((resolve) => setTimeout(resolve, 0))

describe('answering a Needs attention row in the chat composer', () => {
  let application
  let popup
  let form
  let events

  const topicChange = (detail) => popup.dispatchEvent(new CustomEvent('comments--topics:change', { detail }))

  beforeEach(async () => {
    document.head.innerHTML = '<meta name="csrf-token" content="token">'
    document.body.innerHTML = FIXTURE
    popup = document.getElementById('comments-popup')
    application = Application.start()
    application.register('comments--form', FormController)
    await tick()
    form = application.getControllerForElementAndIdentifier(popup, 'comments--form')
    // jsdom's FileList is not constructible.
    jest.spyOn(form, 'clearImageAttachments').mockImplementation(() => {})
    jest.spyOn(form, 'focusTextarea').mockImplementation(() => {})
    form.creativeId = 7
    form.canComment = true
    events = []
    popup.addEventListener('comments--form:attention-reply-ended', (event) => events.push(event.detail))
    global.fetch = jest.fn()
  })

  afterEach(() => {
    application.stop()
    jest.restoreAllMocks()
  })

  test('keeps an unfinished message edit until the user cancels it', () => {
    popup.dataset.inboxUnfinishedEdit = 'Finish editing first'
    form.startEditing({ id: '90', content: 'Original message' })
    form.textareaTarget.value = 'Unsubmitted changes'

    expect(beginAttentionReply(form, TARGET)).toBe(false)
    expect(alertDialog).toHaveBeenCalledWith('Finish editing first')
    expect(form.editingId).toBe('90')
    expect(form.textareaTarget.value).toBe('Unsubmitted changes')
    expect(form._attentionReply).toBeFalsy()

    form.resetForm()
    expect(beginAttentionReply(form, TARGET)).toBe(true)
  })

  test.each(['review', 'question'])('keeps unfinished %s feedback in the topic composer', (type) => {
    popup.dataset.inboxUnfinishedReview = 'Finish your review first'
    const store = form._reviewStore
    store.add(90, 'Latest notice', { type })
    store.saveTextarea('Earlier feedback')
    form.textareaTarget.value = 'Still typing'

    expect(beginAttentionReply(form, TARGET)).toBe(false)
    expect(alertDialog).toHaveBeenCalledWith('Finish your review first')
    expect(store.activeQuote).toMatchObject({ commentId: 90, type, feedback: 'Earlier feedback' })
    expect(form.textareaTarget.value).toBe('Still typing')
    expect(form._attentionReply).toBeFalsy()

    form.cancelQuote()
    expect(beginAttentionReply(form, TARGET)).toBe(true)
  })

  test('the composer names the notification and posts to it', () => {
    topicChange({ topicId: 11, isInbox: true, systemTopicId: 12, readOnly: true })
    expect(form.formTarget.style.display).toBe('none')

    expect(beginAttentionReply(form, TARGET)).toBe(true)
    expect(form.formTarget.style.display).toBe('')
    expect(form.quoteIndicatorTarget.style.display).toBe('')
    expect(form.quoteIndicatorTextTarget.textContent).toBe(TARGET.label)
    expect(form.textareaTarget.placeholder).toBe('Answer here')
    expect(form.submitTarget.dataset.submitMode).toBe('inbox-reply')
    expect(form.focusTextarea).toHaveBeenCalledWith({ explicit: true })

    const data = new FormData()
    appendCommentDestination(data, form, null)
    expect([ data.get('comment[topic_id]'), data.get('inbox_alarm_id') ]).toEqual([ '12', '41' ])

    // Editing a message is never a reply.
    const edit = new FormData()
    appendCommentDestination(edit, form, 5)
    expect([ edit.get('comment[topic_id]'), edit.get('inbox_alarm_id') ]).toEqual([ '11', null ])
  })

  test('a reply is refused while sending or without permission to comment', () => {
    form.sending = true
    expect(beginAttentionReply(form, TARGET)).toBe(false)
    form.sending = false
    form.canComment = false
    expect(beginAttentionReply(form, TARGET)).toBe(false)
    expect(beginAttentionReply(null, TARGET)).toBe(false)
    expect(form._attentionReply).toBeUndefined()
  })

  test('cancelling hands the composer back to the selected topic', () => {
    topicChange({ topicId: 11, isInbox: true, systemTopicId: 12 })
    endAttentionReply(form)
    expect(events).toEqual([])

    beginAttentionReply(form, { alarmId: 41, topicId: 12 })
    expect(form.quoteIndicatorTextTarget.textContent).toBe('')
    form.textareaTarget.value = 'Half an answer'
    // Neither a list reload nor typing turns the reply into the topic's own state.
    popup.dispatchEvent(new CustomEvent('comments--list:loaded'))
    expect(form.submitTarget.dataset.submitMode).toBe('inbox-reply')
    expect(form._drafts._canPersistCurrentDraft()).toBe(false)
    form.textareaTarget.dispatchEvent(new Event('input'))
    expect(form._drafts._draftSaveTimer).toBeNull()

    form.quoteCancelButtonTarget.click()
    expect(form._attentionReply).toBeNull()
    expect(form.textareaTarget.value).toBe('')
    expect(form.textareaTarget.placeholder).toBe('Type a message')
    expect(form.quoteIndicatorTarget.style.display).toBe('none')
    expect(form.submitTarget.dataset.submitMode).toBeUndefined()
    expect(events).toEqual([ { sent: false } ])
  })

  test('ending over the System topic restores its own reply target', () => {
    topicChange({ topicId: 12, isInbox: true, systemTopicId: 12 })
    beginAttentionReply(form, TARGET)
    expect(form.quoteCancelButtonTarget.style.display).toBe('')

    endAttentionReply(form)
    expect(form.quoteIndicatorTextTarget.textContent).toBe('Latest notice')
    expect(form.quoteCancelButtonTarget.style.display).toBe('none')
    expect(form.submitTarget.dataset.submitMode).toBe('inbox-reply')
  })

  test.each([
    [ 'another topic', 11, '', null ],
    [ 'search results', 12, '', 'search' ],
    [ 'the notification topic', 12, '<div class="comment-item"></div>', null ],
  ])('a sent reply settles the row and joins the list only under %s', async (_name, topicId, rendered, manualSearchQuery) => {
    topicChange({ topicId, isInbox: true, systemTopicId: 12 })
    const render = jest.spyOn(form, 'renderCommentHtml').mockImplementation(() => {})
    const list = { manualSearchQuery, allNewerLoaded: true, scrollToBottom: jest.fn(), updateStickiness: jest.fn(), markCommentsRead: jest.fn() }
    jest.spyOn(form, 'listController', 'get').mockReturnValue(list)
    global.fetch.mockResolvedValue({ ok: true, status: 201, text: async () => '<div class="comment-item"></div>' })

    beginAttentionReply(form, TARGET)
    form.textareaTarget.value = 'Go with nine'
    form.submitTarget.click()
    await tick()
    await tick()

    const [ url, request ] = global.fetch.mock.calls[0]
    expect(url).toBe('/creatives/7/comments')
    expect([ request.body.get('comment[topic_id]'), request.body.get('inbox_alarm_id') ]).toEqual([ '12', '41' ])
    expect(events).toEqual([ { sent: true } ])
    expect(list.markCommentsRead).not.toHaveBeenCalled()
    expect(list.scrollToBottom).not.toHaveBeenCalled()
    if (rendered) expect(render).toHaveBeenCalledWith(rendered, { replaceExisting: false })
    else expect(render).not.toHaveBeenCalled()
    expect(form._attentionReply).toBeNull()
  })

  test('keeps edits made while sending and refreshes the settled row on cancel', async () => {
    topicChange({ topicId: 11, isInbox: true, systemTopicId: 12 })
    global.fetch.mockResolvedValue({ ok: true, status: 201, text: async () => 'Reply' })
    beginAttentionReply(form, TARGET)
    form.textareaTarget.value = 'First reply'
    form.submitTarget.click()
    form.textareaTarget.value = 'Follow-up'
    form.textareaTarget.dispatchEvent(new Event('input', { bubbles: true }))
    await tick()
    await tick()

    expect(global.fetch.mock.calls[0][1].body.get('comment[content]')).toBe('First reply')
    expect(form.textareaTarget.value).toBe('Follow-up')
    expect(form._attentionReply.alarmId).toBe('41')
    expect(form.submitTarget.disabled).toBe(false)
    expect(events).toEqual([])
    endAttentionReply(form)
    expect(events).toEqual([ { sent: true } ])
  })

  test('a refused reply keeps its target', async () => {
    topicChange({ topicId: 12, isInbox: true, systemTopicId: 12 })
    beginAttentionReply(form, TARGET)
    const response = { ok: false, status: 409, json: async () => ({ errors: [ 'Refused' ] }) }

    await expect(parseCommentRequestResponse(response, jest.fn(), form)).rejects.toThrow('Refused')
    expect(form.quoteIndicatorTextTarget.textContent).toBe(TARGET.label)
  })

  test.each([true, false])('restores attachments and privacy only to their own draft (same: %s)', (same) => {
    topicChange({ topicId: 11, isInbox: true, systemTopicId: 12 })
    form._drafts._activeDraftKey = '7:11'
    form.privateCheckboxTarget.checked = true
    const files = [new File(['image'], 'draft.png')]
    jest.spyOn(form, 'currentImageFiles').mockReturnValueOnce(files)
    const restore = jest.spyOn(form, 'setImageFiles').mockImplementation(() => {})
    beginAttentionReply(form, TARGET)
    beginAttentionReply(form, { ...TARGET, alarmId: 42 })
    expect(form.privateCheckboxTarget.checked).toBe(false)
    if (!same) form._drafts._activeDraftKey = '7:13'
    endAttentionReply(form)
    expect(form.privateCheckboxTarget.checked).toBe(same)
    if (same) expect(restore).toHaveBeenCalledWith(files)
    else expect(restore).not.toHaveBeenCalled()
  })

  test('switching notifications never imports the underlying topic draft', () => {
    topicChange({ topicId: 11, isInbox: true, systemTopicId: 12 })
    jest.spyOn(form, '_restoreDraft').mockImplementation(() => { form.textareaTarget.value = 'Private draft' })
    beginAttentionReply(form, TARGET)
    form.textareaTarget.value = 'Unfinished answer'
    beginAttentionReply(form, TARGET)
    expect(form.textareaTarget.value).toBe('Unfinished answer')
    beginAttentionReply(form, { ...TARGET, alarmId: 42 })
    expect(form.textareaTarget.value).toBe('')
    expect(events).toEqual([])
    endAttentionReply(form)
    expect(form.textareaTarget.value).toBe('Private draft')
  })

  test('leaving mid-send protects the next draft even after a CSRF retry', async () => {
    topicChange({ topicId: 11, isInbox: true, systemTopicId: 12 })
    const list = { allNewerLoaded: false, resetToLatest: jest.fn() }
    jest.spyOn(form, 'listController', 'get').mockReturnValue(list)
    global.fetch.mockResolvedValueOnce({ ok: false, status: 422 })
      .mockResolvedValueOnce({ headers: new Headers({ 'X-CSRF-Token': 'fresh' }) })
      .mockResolvedValueOnce({ ok: true, status: 201, text: async () => 'Reply' })
    beginAttentionReply(form, TARGET)
    form.textareaTarget.value = 'Answer'
    form.submitTarget.click()
    endAttentionReply(form)
    form.textareaTarget.value = 'Next draft'
    await tick()
    await tick()
    expect(global.fetch).toHaveBeenCalledTimes(3)
    expect(form.textareaTarget.value).toBe('Next draft')
    expect(list.resetToLatest).not.toHaveBeenCalled()
    expect(events).toEqual([ { sent: false } ])
  })
})
