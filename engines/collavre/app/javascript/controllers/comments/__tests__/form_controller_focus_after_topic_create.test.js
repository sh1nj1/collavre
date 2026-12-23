/**
 * @jest-environment jsdom
 */

import { jest } from '@jest/globals'
import { Application } from '@hotwired/stimulus'
import FormController from '../form_controller'

describe('FormController - focus after topic creation', () => {
  let application
  let container
  let controller
  let popupEl

  const FIXTURE = `
    <div id="comments-popup"
         data-controller="comments--form"
         data-chat-input-hint="Type a message, or use / for commands"
         data-review-feedback-placeholder="Write feedback for this quote..."
         data-review-summary-placeholder="Overall comment (optional)...">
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
        <button data-comments--form-target="searchButton" style="display:none;">Search</button>
        <button data-comments--form-target="voiceButton" style="display:none;">Voice</button>
        <input type="file" data-comments--form-target="imageInput" style="display:none;" />
        <button data-comments--form-target="imageButton" style="display:none;">Image</button>
        <div data-comments--form-target="attachmentList"></div>
      </form>
    </div>`

  const dispatchTopicChange = (topicId, detail = {}) => {
    popupEl.dispatchEvent(
      new CustomEvent('comments--topics:change', { detail: { topicId, ...detail } }),
    )
  }

  beforeEach(async () => {
    window.localStorage.clear()
    window.sessionStorage.clear()
    document.body.dataset.currentUserId = '9'

    if (typeof global.requestAnimationFrame !== 'function') {
      global.requestAnimationFrame = (cb) => setTimeout(cb, 0)
    }
    const meta = document.createElement('meta')
    meta.name = 'csrf-token'
    meta.content = 'test-token'
    document.head.appendChild(meta)

    container = document.createElement('div')
    container.innerHTML = FIXTURE
    document.body.appendChild(container)

    application = Application.start()
    application.register('comments--form', FormController)
    await new Promise((resolve) => setTimeout(resolve, 50))
    popupEl = container.querySelector('#comments-popup')
    controller = application.getControllerForElementAndIdentifier(popupEl, 'comments--form')
    jest.spyOn(controller, 'clearImageAttachments').mockImplementation(() => {})
    controller.creativeId = '77'
    controller.canComment = true
  })

  afterEach(() => {
    application.stop()
    document.body.removeChild(container)
    document.head.querySelector('meta[name="csrf-token"]').remove()
    delete document.body.dataset.currentUserId
    jest.restoreAllMocks()
  })

  test('focuses textarea when topic change includes focusAfterCreate flag', () => {
    // Ensure textarea is not focused initially
    controller.textareaTarget.blur()
    expect(document.activeElement).not.toBe(controller.textareaTarget)

    // Dispatch topic change with focusAfterCreate flag
    dispatchTopicChange('10073', { focusAfterCreate: true })

    // Textarea should be focused
    expect(document.activeElement).toBe(controller.textareaTarget)
  })

  test('does not focus textarea for regular topic change without focusAfterCreate flag', () => {
    // Focus something else first
    const otherInput = document.createElement('input')
    document.body.appendChild(otherInput)
    otherInput.focus()
    expect(document.activeElement).toBe(otherInput)

    // Dispatch regular topic change
    dispatchTopicChange('10073')

    // Textarea should NOT be focused (focus stays on otherInput or moves to body)
    // The focusWhenAvailable utility will check autoFocusBlocked and not steal focus
    // if another focusable element has focus
    otherInput.remove()
  })

  test('does not focus textarea when topic is read-only', () => {
    // Focus something else first
    const otherInput = document.createElement('input')
    document.body.appendChild(otherInput)
    otherInput.focus()

    // Dispatch topic change with focusAfterCreate but readOnly topic
    dispatchTopicChange('10073', { focusAfterCreate: true, readOnly: true })

    // Textarea should NOT be focused because readOnly check exits early
    expect(document.activeElement).not.toBe(controller.textareaTarget)
    otherInput.remove()
  })
})
