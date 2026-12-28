/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'
import { Application } from '@hotwired/stimulus'
import FormController from '../form_controller'
import CommentController from '../../comment_controller'
import { appendCommentDestination, parseCommentRequestResponse } from '../comment_form_request'
import { beginAttentionReply } from '../attention_reply'

const T = 'data-comments--form-target'
const item = (id, text, userId = '') => `
  <div class="comment-item" id="comment_${id}" data-controller="comment" data-comment-id="${id}" data-user-id="${userId}">
    <button type="button" class="inbox-reply-comment-btn" data-action="click->comment#replyInInbox">Reply</button>
    <div class="comment-content">${text}</div>
  </div>`
const FIXTURE = `
  <div id="comments-popup" data-controller="comments--form" data-chat-input-hint="Type a message"
       data-inbox-reply-button="Reply">
    <div id="comments-list">${item(80, 'Older notice')}${item(85, 'My earlier answer', '3')}${item(90, 'Latest notice')}</div>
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

const settle = () => new Promise((resolve) => setTimeout(resolve, 30))

describe('choosing which inbox System message the composer answers', () => {
  let application
  let popup
  let form
  let list

  const topicChange = (detail) => popup.dispatchEvent(new CustomEvent('comments--topics:change', { detail }))
  const openSystemTopic = () => topicChange({ topicId: 12, isInbox: true, systemTopicId: 12 })
  const replyButton = (id) => document.querySelector(`#comment_${id} .inbox-reply-comment-btn`)
  const reloadList = () => popup.dispatchEvent(new CustomEvent('comments--list:loaded'))
  const shown = () => form.quoteIndicatorTarget.style.display === 'none' ? null : form.quoteIndicatorTextTarget.textContent
  const sentAlarmId = () => {
    const data = new FormData()
    appendCommentDestination(data, form, null)
    return data.get('inbox_alarm_id')
  }
  const sentPicked = () => {
    const data = new FormData()
    appendCommentDestination(data, form, null)
    return data.get('inbox_alarm_picked')
  }
  const refuse = () => parseCommentRequestResponse(
    { ok: false, status: 409, json: async () => ({ errors: [ 'Refused' ] }) }, () => {}, form
  ).catch(() => {})

  beforeEach(async () => {
    document.head.innerHTML = '<meta name="csrf-token" content="token">'
    document.body.innerHTML = FIXTURE
    popup = document.getElementById('comments-popup')
    list = document.getElementById('comments-list')
    application = Application.start()
    application.register('comments--form', FormController)
    application.register('comment', CommentController)
    await settle()
    form = application.getControllerForElementAndIdentifier(popup, 'comments--form')
    // jsdom's FileList is not constructible.
    jest.spyOn(form, 'clearImageAttachments').mockImplementation(() => {})
    jest.spyOn(form, 'focusTextarea').mockImplementation(() => {})
    form.creativeId = 7
    form.canComment = true
  })

  afterEach(() => {
    application.stop()
    jest.restoreAllMocks()
  })

  test('a message\'s Reply button pins it through new notifications, reloads and sends', async () => {
    openSystemTopic()
    expect(shown()).toBe('Latest notice')
    expect(form.quoteCancelButtonTarget.style.display).toBe('none')

    replyButton(80).click()
    expect(shown()).toBe('Older notice')
    expect(sentAlarmId()).toBe('80')
    expect(form.quoteCancelButtonTarget.style.display).toBe('')
    expect(form.submitTarget.dataset.submitMode).toBe('inbox-reply')
    expect(form.focusTextarea).toHaveBeenCalledWith({ explicit: true })

    list.insertAdjacentHTML('beforeend', item(95, 'Brand new notice'))
    reloadList()
    expect(sentAlarmId()).toBe('80')

    // The pinned message can leave the page (a reload around newer messages).
    document.getElementById('comment_80').remove()
    form.resetForm({ afterSubmission: true })
    await settle()
    expect(shown()).toBe('Older notice')
    expect(sentAlarmId()).toBe('80')

    // Another message, including one of the user's own answers, replaces the pin.
    replyButton(85).click()
    expect(shown()).toBe('My earlier answer')
    expect(sentAlarmId()).toBe('85')

    form.quoteCancelButtonTarget.click()
    await settle()
    expect(shown()).toBe('Brand new notice')
    expect(sentAlarmId()).toBe('95')
    expect(form.quoteCancelButtonTarget.style.display).toBe('none')
  })

  test('the pin label is shortened and tolerates a message without content', async () => {
    openSystemTopic()
    list.insertAdjacentHTML('beforeend', item(96, 'x'.repeat(150)))
    await settle()
    replyButton(96).click()
    expect(shown()).toBe('x'.repeat(100) + '…')

    document.querySelector('#comment_80 .comment-content').remove()
    replyButton(80).click()
    expect(shown()).toBe('')
    expect(sentAlarmId()).toBe('80')
  })

  test('pinning is refused outside the inbox, while editing and under an attention reply', () => {
    const target = document.getElementById('comment_80')
    expect(form.pinInboxReplyTarget(target)).toBe(false)
    // An inbox whose System topic is unknown has nowhere to open.
    topicChange({ topicId: '', isInbox: true })
    expect(form.pinInboxReplyTarget(target)).toBe(false)
    expect(form._inboxReplyPin).toBeFalsy()

    openSystemTopic()
    form.startEditing({ id: '85', content: 'My earlier answer' })
    expect(form.pinInboxReplyTarget(target)).toBe(false)
    form.resetForm()

    beginAttentionReply(form, { alarmId: 41, topicId: 12, label: 'Row' })
    expect(form.pinInboxReplyTarget(target)).toBe(false)
    expect(form._inboxReplyPin).toBeFalsy()
  })

  test('Reply in All Messages opens the System topic with that message pinned', () => {
    const switchToTopic = jest.fn((topicId) => topicChange({ topicId, isInbox: true, systemTopicId: 12 }))
    jest.spyOn(form, 'listController', 'get').mockReturnValue({ switchToTopic })
    topicChange({ topicId: '', isInbox: true, systemTopicId: 12 })
    expect(shown()).toBeNull()

    replyButton(80).click()
    expect(switchToTopic).toHaveBeenCalledWith(12)
    expect(shown()).toBe('Older notice')
    expect(sentAlarmId()).toBe('80')
    expect(document.getElementById('comment_80').classList).toContain('inbox-reply-target')
  })

  test('cancelling an attention reply keeps the pin it covered', () => {
    openSystemTopic()
    replyButton(80).click()
    beginAttentionReply(form, { alarmId: 41, topicId: 12, label: 'Row' })

    form.quoteCancelButtonTarget.click()
    expect(form._attentionReply).toBeNull()
    expect(shown()).toBe('Older notice')
    expect(sentAlarmId()).toBe('80')
  })

  test('a reload keeps the default target only while an answer to it is being written', () => {
    openSystemTopic()
    list.insertAdjacentHTML('beforeend', item(95, 'Brand new notice'))
    form.textareaTarget.value = 'Half an answer'
    reloadList()
    expect(shown()).toBe('Latest notice')
    expect(sentAlarmId()).toBe('90')

    // Gone from the page: the answer can only go to what is shown now.
    document.getElementById('comment_90').remove()
    reloadList()
    expect(sentAlarmId()).toBe('95')

    list.insertAdjacentHTML('beforeend', item(97, 'Newest notice'))
    form.textareaTarget.value = '  '
    reloadList()
    expect(shown()).toBe('Newest notice')
  })

  test('leaving the topic or closing the chat drops the pin', () => {
    openSystemTopic()
    replyButton(80).click()
    topicChange({ topicId: 13, isInbox: true, systemTopicId: 12 })
    expect(shown()).toBeNull()
    expect(form.submitTarget.dataset.submitMode).toBeUndefined()
    openSystemTopic()
    expect(sentAlarmId()).toBe('90')

    replyButton(80).click()
    form.onPopupClosed()
    expect(form._inboxReplyPin).toBeNull()
  })

  test('leaving with quoted feedback in progress drops the pin and leaves the review button alone', () => {
    openSystemTopic()
    replyButton(80).click()
    form.appendReviewQuote(90, 'Latest notice')
    const mode = form.submitTarget.dataset.submitMode

    topicChange({ topicId: 13, isInbox: true, systemTopicId: 12 })
    expect(form._inboxReplyPin).toBeNull()
    expect(form.submitTarget.dataset.submitMode).toBe(mode)
  })

  test('a refused reply to a pinned message that is gone falls back to the latest notification', async () => {
    openSystemTopic()
    replyButton(80).click()
    await refuse()
    expect(sentAlarmId()).toBe('80')

    document.getElementById('comment_80').remove()
    await refuse()
    expect(shown()).toBe('Latest notice')
    expect(form.quoteCancelButtonTarget.style.display).toBe('none')

    // With no notification left there is nothing to name.
    replyButton(85).click()
    list.innerHTML = ''
    await refuse()
    expect(shown()).toBeNull()
    expect(sentAlarmId()).toBe('')
  })

  describe('highlighting the target message', () => {
    const highlighted = () => [...document.querySelectorAll('.comment-item.inbox-reply-target')]
      .map((el) => el.dataset.commentId)

    test('the highlight follows the shown target and nothing else', async () => {
      expect(highlighted()).toEqual([])
      openSystemTopic()
      expect(highlighted()).toEqual(['90'])

      replyButton(80).click()
      expect(highlighted()).toEqual(['80'])

      // A new notification and a reload leave the pinned message highlighted.
      list.insertAdjacentHTML('beforeend', item(95, 'Brand new notice'))
      reloadList()
      expect(highlighted()).toEqual(['80'])

      form.quoteCancelButtonTarget.click()
      await settle()
      expect(highlighted()).toEqual(['95'])

      topicChange({ topicId: 13, isInbox: true, systemTopicId: 12 })
      expect(highlighted()).toEqual([])
    })

    test('a re-rendered target gets its highlight back when it connects', async () => {
      openSystemTopic()
      replyButton(80).click()
      document.getElementById('comment_80').outerHTML = item(80, 'Older notice, edited')
      expect(highlighted()).toEqual([])
      await settle()
      expect(highlighted()).toEqual(['80'])
    })

    test('a pinned message that is not on the page highlights nothing', () => {
      openSystemTopic()
      replyButton(80).click()
      document.getElementById('comment_80').remove()
      reloadList()
      expect(shown()).toBe('Older notice')
      expect(highlighted()).toEqual([])
    })

    test('an attention reply clears the highlight until it ends', () => {
      openSystemTopic()
      replyButton(80).click()
      beginAttentionReply(form, { alarmId: 41, topicId: 12, label: 'Row' })
      expect(highlighted()).toEqual([])

      form.quoteCancelButtonTarget.click()
      expect(highlighted()).toEqual(['80'])
    })
  })

  test('editing a notice keeps its topic and hides the composer again once saved', async () => {
    global.fetch = jest.fn(async () => ({ ok: true, headers: new Headers(), text: async () => '<div></div>' }))
    const updated = jest.fn()
    popup.addEventListener('comments--form:notice-updated', updated)
    const renderHtml = jest.spyOn(form, 'renderCommentHtml')
    topicChange({ topicId: 12, isInbox: true, systemTopicId: 12, readOnly: true })
    form.updateFormVisibility()
    expect(form.formTarget.style.display).toBe('none')

    form.startEditing({ id: '85', content: 'Corrected answer', notice: true })
    expect(form.formTarget.style.display).toBe('')
    form.handleSend(new Event('click', { cancelable: true }))
    await settle()

    const [url, { method, body }] = global.fetch.mock.calls[0]
    expect([url, method]).toEqual(['/creatives/7/comments/85', 'PATCH'])
    expect(body.get('comment[content]')).toBe('Corrected answer')
    expect(body.has('comment[topic_id]')).toBe(false)
    expect(updated).toHaveBeenCalledTimes(1)
    expect(renderHtml).not.toHaveBeenCalled()
    expect(form.editingNotice).toBe(false)
    expect(form.formTarget.style.display).toBe('none')
  })

  test('a quoted question goes to the pinned message, not the latest notification', () => {
    const fetchMock = jest.fn(() => new Promise(() => {}))
    global.fetch = fetchMock
    openSystemTopic()
    replyButton(80).click()

    form._sendQuestionQuote({ id: 'q1', commentId: '90', text: 'Latest notice', type: 'question', feedback: 'Why?' })

    const body = fetchMock.mock.calls[0][1].body
    expect(body.get('comment[review_type]')).toBe('question')
    expect(body.get('comment[topic_id]')).toBe('12')
    expect(body.get('inbox_alarm_id')).toBe('80')
  })

  test('the request says when the user picked the target, even the latest notification', () => {
    openSystemTopic()
    expect(sentPicked()).toBeNull()

    replyButton(90).click()

    expect(sentAlarmId()).toBe('90')
    expect(sentPicked()).toBe('1')
  })
})
