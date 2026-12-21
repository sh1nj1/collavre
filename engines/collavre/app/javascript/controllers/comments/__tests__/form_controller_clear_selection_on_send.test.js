/**
 * @jest-environment jsdom
 */

import { prefillResend } from '../resend_prefill'
import { jest } from '@jest/globals'
import { Application } from '@hotwired/stimulus'
import FormController from '../form_controller'

// A plain click selects a chat message, so messages get selected by accident.
// Sending a message must drop that selection (and its action bar).
describe('FormController - clears message selection on send', () => {
  let application
  let container
  let controller
  let listController
  // The duplicate-send guard is module-scoped and keyed by creative, and these
  // sends never settle, so each test needs a creative of its own.
  let creativeSeq = 0

  const FIXTURE = `
    <div id="comments-popup"
         data-controller="comments--form"
         data-review-feedback-placeholder="Write feedback for this quote..."
         data-review-summary-placeholder="Overall comment (optional)..."
         data-review-add-quote="+ Add"
         data-review-send="Send review"
         data-review-send-question="Send question"
         data-review-type-review="💬"
         data-review-type-question="❓"
         data-review-type-review-label="Review"
         data-review-type-question-label="Question">
      <form data-comments--form-target="form">
        <input type="hidden" name="comment[quoted_comment_id]" data-comments--form-target="quotedCommentId" value="" />
        <input type="hidden" name="comment[quoted_text]" data-comments--form-target="quotedText" value="" />
        <div data-comments--form-target="quoteIndicator" style="display:none;">
          <span data-comments--form-target="quoteIndicatorText"></span>
        </div>
        <div class="review-quotes-container" data-comments--form-target="reviewQuotesContainer" style="display:none;"></div>
        <textarea data-comments--form-target="textarea" rows="2"></textarea>
        <input type="checkbox" data-comments--form-target="privateCheckbox" />
        <button type="submit" data-comments--form-target="submit">Send</button>
        <button data-comments--form-target="cancel" style="display:none;">Cancel</button>
        <button data-comments--form-target="moveButton" style="display:none;">Move</button>
        <button data-comments--form-target="searchButton" style="display:none;">Search</button>
        <button data-comments--form-target="voiceButton" style="display:none;">Voice</button>
        <input type="file" data-comments--form-target="imageInput" style="display:none;" />
        <button data-comments--form-target="imageButton" style="display:none;">Image</button>
        <div data-comments--form-target="attachmentList"></div>
      </form>
    </div>`

  beforeEach(async () => {
    const meta = document.createElement('meta')
    meta.name = 'csrf-token'
    meta.content = 'test-token'
    document.head.appendChild(meta)

    if (!global.DataTransfer) {
      global.DataTransfer = class {
        constructor() {
          this.files = []
          this.items = { add: (file) => this.files.push(file) }
        }
      }
    }

    container = document.createElement('div')
    container.innerHTML = FIXTURE
    document.body.appendChild(container)

    application = Application.start()
    application.register('comments--form', FormController)
    await new Promise((r) => setTimeout(r, 50))
    controller = application.getControllerForElementAndIdentifier(
      container.querySelector('#comments-popup'),
      'comments--form',
    )
    controller.creativeId = `clear-selection-${++creativeSeq}`
    controller.currentTopicId = '10073'

    listController = { selection: new Set(), clearSelection: jest.fn() }
    Object.defineProperty(controller, 'listController', { get: () => listController, configurable: true })
    global.fetch = jest.fn(() => new Promise(() => {}))
  })

  afterEach(() => {
    application.stop()
    document.body.removeChild(container)
    document.querySelectorAll('meta[name="csrf-token"]').forEach((meta) => meta.remove())
  })

  const send = () => controller.handleSend(new Event('click', { cancelable: true }))

  test('sending from a historical page reloads the latest page instead of appending across a gap', async () => {
    listController.allNewerLoaded = false
    listController.resetToLatest = jest.fn()
    controller.renderCommentHtml = jest.fn()
    controller.clearImageAttachments = jest.fn() // jsdom cannot assign the mock DataTransfer files.

    controller.textareaTarget.value = 'hello'
    fetch.mockResolvedValueOnce({ ok: true, text: async () => '<div>sent</div>' })
    send()
    await new Promise(resolve => setTimeout(resolve, 0))
    expect(listController.resetToLatest).toHaveBeenCalledTimes(1)
    expect(controller.renderCommentHtml).not.toHaveBeenCalled()
  })

  test('sending a message clears the selected messages', () => {
    listController.selection.add('1')
    controller.textareaTarget.value = 'hello'

    send()

    expect(global.fetch).toHaveBeenCalledTimes(1)
    expect(listController.clearSelection).toHaveBeenCalledTimes(1)
  })

  test('sending with nothing selected leaves the list untouched', () => {
    controller.textareaTarget.value = 'hello'

    send()

    expect(global.fetch).toHaveBeenCalledTimes(1)
    expect(listController.clearSelection).not.toHaveBeenCalled()
  })

  test('an empty send that is rejected keeps the selection', () => {
    listController.selection.add('1')
    controller.textareaTarget.value = '   '

    send()

    expect(global.fetch).not.toHaveBeenCalled()
    expect(listController.clearSelection).not.toHaveBeenCalled()
  })

  test('sending without a list controller does not throw', () => {
    listController = null
    controller.textareaTarget.value = 'hello'

    expect(send).not.toThrow()
    expect(global.fetch).toHaveBeenCalledTimes(1)
  })

  test('sending a question quote clears the selected messages', () => {
    listController.selection.add('1')
    controller.appendReviewQuote('55', 'quoted text', { type: 'question' })
    controller.textareaTarget.value = 'why?'

    send()

    expect(global.fetch).toHaveBeenCalledTimes(1)
    expect(listController.clearSelection).toHaveBeenCalledTimes(1)
  })

  describe('resend composer', () => {
    let textarea, message
    const key = (target, key) => target.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }))
    const settle = () => new Promise(resolve => setTimeout(resolve, 0))

    beforeEach(() => {
      document.body.dataset.currentUserId = '1'
      controller.canComment = true
      textarea = controller.textareaTarget
      const listTarget = document.createElement('div')
      container.appendChild(listTarget)
      listTarget.innerHTML = `<div class="comment-item" id="comment_19" data-comment-id="19" data-user-id="1"
        data-topic-id="10073" data-resend-count="2"><button class="edit-comment-btn" data-comment-content="Deploy"></button></div>
        <div class="comment-item" data-user-id="4" data-ai-user="true"></div>`
      message = listTarget.firstElementChild
      Object.assign(listController, { formController: controller, element: controller.element,
        currentTopicId: controller.currentTopicId, creativeId: controller.creativeId, listTarget,
        updateSelectionActionBar: jest.fn(), loadInitialComments: jest.fn() })
      Object.assign(controller.element.dataset, { resendLabel: 'Resend', resendConfirmation: 'Resend this message?' })
    })

    afterEach(() => { delete document.body.dataset.currentUserId })

    test.each(['10073', 10073])('refreshing the same topic (%p) keeps the resend button and confirmation', async (topicId) => {
      prefillResend(listController)
      controller.element.dispatchEvent(new CustomEvent('comments--topics:change', { detail: { topicId } }))

      expect(textarea.value).toBe('Deploy')
      expect(controller.submitTarget.dataset.submitMode).toBe('resend')
      expect(controller.submitTarget.title).toBe('Resend')
      controller.submitTarget.click()
      expect(document.activeElement.textContent).toBe('Resend')
      key(document, 'Escape')
      await settle()
      expect(fetch).not.toHaveBeenCalled()
    })

    test.each([{ topicId: '99' }, { topicId: '10073', readOnly: true }])('clears the suggestion when the topic changes to %p', detail => {
      prefillResend(listController)
      controller.element.dispatchEvent(new CustomEvent('comments--topics:change', { detail }))

      expect(textarea.value).toBe('')
      expect(controller.submitTarget.dataset.submitMode).toBeUndefined()
    })

    test('Enter opens the shared dialog, Escape restores the composer, confirm sends once', async () => {
      prefillResend(listController)
      expect(textarea.value).toBe('Deploy')
      expect([textarea.selectionStart, textarea.selectionEnd]).toEqual([0, 6])
      expect(controller.submitTarget.dataset.submitMode).toBe('resend')
      textarea.focus()
      key(textarea, 'Enter')
      expect(document.activeElement.textContent).toBe('Resend')
      expect(message.classList.contains('resend-source')).toBe(true)
      expect(fetch).not.toHaveBeenCalled()
      key(document, 'Escape')
      await settle()
      expect(message.classList.contains('resend-source')).toBe(false)
      expect(textarea.value).toBe('Deploy')
      expect(fetch).not.toHaveBeenCalled()
      fetch.mockResolvedValue({ ok: true })
      controller.submitTarget.click()
      key(document, 'Enter')
      await settle()
      expect(fetch).toHaveBeenCalledTimes(1)
      expect(fetch.mock.calls[0][0]).toMatch(/comments\/19\/resend$/)
      expect(JSON.parse(fetch.mock.calls[0][1].body).expected_source.content).toBe('Deploy')
      expect(listController.loadInitialComments).toHaveBeenCalled()
      expect(textarea.value).toBe('')
    })

    test('editing switches to ordinary send and Escape dismisses untouched suggestions', () => {
      prefillResend(listController)
      key(textarea, 'Escape')
      expect(textarea.value).toBe('')
      prefillResend(listController)
      textarea.value = 'Changed'
      textarea.dispatchEvent(new Event('input', { bubbles: true }))
      expect(controller.submitTarget.dataset.submitMode).toBeUndefined()
      send()
      expect(fetch.mock.calls[0][0]).not.toMatch(/resend/)
    })

    test.each(['draft', 'first retry', 'other topic', 'later human', 'read only', 'search', 'blank'])('skips %s', reason => {
      if (reason === 'draft') textarea.value = 'Keep'
      if (reason === 'first retry') message.dataset.resendCount = '1'
      if (reason === 'other topic') message.dataset.topicId = '2'
      if (reason === 'later human') message.nextElementSibling.dataset.aiUser = 'false'
      if (reason === 'read only') controller.readOnlyTopic = true
      if (reason === 'search') listController.manualSearchQuery = 'Deploy'
      if (reason === 'blank') message.firstElementChild.dataset.commentContent = ''
      prefillResend(listController)
      expect(textarea.value).toBe(reason === 'draft' ? 'Keep' : '')
    })

    test('drops stale text if the original changes during confirmation', async () => {
      prefillResend(listController)
      send()
      message.firstElementChild.dataset.commentContent = 'Changed'
      key(document, 'Enter')
      await settle()
      expect(fetch).not.toHaveBeenCalled()
      expect(textarea.value).toBe('')
    })

    test('a suggestion is not persisted as a draft or carried to another topic', () => {
      controller._drafts._activeDraftKey = controller.creativeId
      const persist = jest.spyOn(controller._drafts, '_persistDraftSnapshot')
      prefillResend(listController)
      controller._flushDraftSave()
      expect(persist).not.toHaveBeenCalled()
      controller.handleTopicChange({ detail: { topicId: '99' } })
      expect(textarea.value).toBe('')
      expect(controller.resendSource).toBeNull()
    })

    test('text changed without an input event is sent as an ordinary message', () => {
      prefillResend(listController)
      textarea.value = 'Changed'
      send()
      expect(controller.resendSource).toBeNull()
      expect(controller.submitTarget.dataset.submitMode).toBeUndefined()
      expect(fetch).toHaveBeenCalledTimes(1)
      expect(fetch.mock.calls[0][0]).not.toMatch(/resend/)
    })

    test('dictating over a suggestion leaves resend mode so the text is saved as a draft', () => {
      controller._drafts._activeDraftKey = controller.creativeId
      const persist = jest.spyOn(controller._drafts, '_persistDraftSnapshot')
      prefillResend(listController)
      controller.handleRecognitionResult({ resultIndex: 0, results: [Object.assign([{ transcript: 'to staging' }], { isFinal: true })] })
      expect(textarea.value).toBe('Deploy to staging')
      expect(controller.resendSource).toBeNull()
      expect(controller.submitTarget.dataset.submitMode).toBeUndefined()
      controller._flushDraftSave()
      expect(persist).toHaveBeenCalledWith(expect.objectContaining({ text: 'Deploy to staging' }))
    })

    test('does not resend if the topic changes during confirmation', async () => {
      prefillResend(listController)
      send()
      listController.currentTopicId = '99'
      key(document, 'Enter')
      await settle()
      expect(fetch).not.toHaveBeenCalled()
    })

    test('Escape without a suggestion still cancels running agent tasks', () => {
      const presence = { cancelAllAgentTasks: jest.fn() }
      Object.defineProperty(controller, 'presenceController', { get: () => presence, configurable: true })
      textarea.value = 'Typing'
      key(textarea, 'Escape')
      expect(presence.cancelAllAgentTasks).toHaveBeenCalledTimes(1)
      expect(textarea.value).toBe('Typing')
    })

    test('Enter picks a mention instead of sending while the mention menu is open', () => {
      jest.spyOn(controller, 'isMentionMenuVisible').mockReturnValue(true)
      textarea.value = 'Hello @a'
      key(textarea, 'Enter')
      expect(fetch).not.toHaveBeenCalled()
      expect(textarea.value).toBe('Hello @a')
    })

    test('never sends a removed source as a new message', () => {
      prefillResend(listController)
      message.remove()
      send()
      expect(textarea.value).toBe('')
      expect(fetch).not.toHaveBeenCalled()
    })
  })
})
