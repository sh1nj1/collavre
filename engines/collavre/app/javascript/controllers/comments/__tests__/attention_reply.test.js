/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'
import { Application } from '@hotwired/stimulus'
import FormController from '../form_controller'
import { appendCommentDestination, parseCommentRequestResponse } from '../comment_form_request'
import { beginAttentionReply, endAttentionReply } from '../attention_reply'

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
    [ 'another topic', 11, '' ],
    [ 'the notification topic', 12, '<div class="comment-item"></div>' ],
  ])('a sent reply settles the row and joins the list only under %s', async (_name, topicId, rendered) => {
    topicChange({ topicId, isInbox: true, systemTopicId: 12 })
    const render = jest.spyOn(form, 'renderCommentHtml').mockImplementation(() => {})
    const list = { allNewerLoaded: true, scrollToBottom: jest.fn(), updateStickiness: jest.fn(), markCommentsRead: jest.fn() }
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
    expect(render).toHaveBeenCalledWith(rendered, { replaceExisting: false })
    expect(form._attentionReply).toBeNull()
  })

  test('a refused reply keeps its target', async () => {
    topicChange({ topicId: 12, isInbox: true, systemTopicId: 12 })
    beginAttentionReply(form, TARGET)
    const response = { ok: false, status: 409, json: async () => ({ errors: [ 'Refused' ] }) }

    await expect(parseCommentRequestResponse(response, jest.fn(), form)).rejects.toThrow('Refused')
    expect(form.quoteIndicatorTextTarget.textContent).toBe(TARGET.label)
  })

  test('a reply cancelled while it is being sent still stays out of another topic', async () => {
    topicChange({ topicId: 11, isInbox: true, systemTopicId: 12 })
    beginAttentionReply(form, TARGET)
    appendCommentDestination(new FormData(), form, null)
    endAttentionReply(form)
    const response = { ok: true, status: 201, text: async () => '<div class="comment-item"></div>' }

    await expect(parseCommentRequestResponse(response, jest.fn(), form)).resolves.toBe('')
    await expect(parseCommentRequestResponse(response, jest.fn(), form)).resolves.toContain('comment-item')
  })
})
