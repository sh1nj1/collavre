/**
 * @jest-environment jsdom
 */

import { jest } from '@jest/globals'
import { Application } from '@hotwired/stimulus'
import FormController from '../form_controller'
import { quoteSlide, quoteSlideSelection } from '../slide_quote'
import { findLatestAlarm } from '../inbox_reply_target'
import CommentController from '../../comment_controller'
import chatDrafts from '../../../lib/chat_drafts'
import { TOUCH_HANDLE_CLEARANCE } from '../../../lib/touch_selection_watch'
import { watchMessageSelection } from '../../../lib/quote_selection_popup'

// jsdom has no CSS.escape; creative_quote uses it to build row selectors.
if (!globalThis.CSS?.escape) {
  globalThis.CSS = { ...(globalThis.CSS || {}), escape: (value) => String(value).replace(/["\\]/g, '\\$&') }
}

describe('FormController - Review Quote Chips', () => {
  let application
  let container
  let controller

  beforeEach(async () => {
    if (!global.DataTransfer) {
      global.DataTransfer = class {
        constructor() {
          this.files = []
          this.items = {
            add: (file) => this.files.push(file),
          }
        }
      }
    }

    container = document.createElement('div')
    container.innerHTML = `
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
          <select name="comment[agent_run_options][reasoning_effort]">
            <option value="">Agent default</option>
            <option value="max">max</option>
          </select>
        </form>
      </div>
    `
    document.body.appendChild(container)

    application = Application.start()
    application.register('comments--form', FormController)

    await new Promise((resolve) => setTimeout(resolve, 50))
    const el = container.querySelector('#comments-popup')
    controller = application.getControllerForElementAndIdentifier(el, 'comments--form')
  })

  afterEach(() => {
    application.stop()
    document.body.removeChild(container)
  })

  test.each([
    ['', null],
    ['<div class="comment-item" data-user-id="42"><div class="comment-content">User</div></div>', null],
    ['<div class="comment-item"><div class="comment-content">First</div></div><div class="comment-item"><div class="comment-content">Latest</div></div>', 'Latest'],
    ['<div class="comment-item"></div>', null],
  ])('finds the latest alarm content or returns null: %s', (html, expected) => {
    const list = document.createElement('div')
    list.id = 'comments-list'
    list.innerHTML = html
    container.appendChild(list)

    expect(findLatestAlarm()?.textContent ?? null).toBe(expected)
  })

  // Helper accessors for the refactored store-based API
  const getQuotes = (ctrl) => ctrl._reviewStore.quotes
  const getActiveId = (ctrl) => ctrl._reviewStore.activeId

  describe('quoteSlide (slide chat)', () => {
    test('quotes a slide as a document-mode review', () => {
      quoteSlide(controller, 11, 'Slide text', { label: 'Slide 2' })

      expect(getQuotes(controller)).toEqual([
        expect.objectContaining({ creativeId: 11, commentId: null, label: 'Slide 2', text: 'Slide text', type: 'review' }),
      ])
    })

    test('ignores a slide without id or text, or one already quoted', () => {
      quoteSlide(controller, null, 'Slide text')
      quoteSlide(controller, 11, '')
      expect(getQuotes(controller)).toHaveLength(0)

      quoteSlide(controller, 11, 'Slide text')
      quoteSlide(controller, '11', 'Slide text again')
      expect(getQuotes(controller)).toHaveLength(1)
    })

    test('the next slide replaces a slide quote without feedback', () => {
      quoteSlide(controller, 11, 'Slide two')
      quoteSlide(controller, 12, 'Slide three')

      expect(getQuotes(controller).map(q => q.creativeId)).toEqual([12])
      expect(getActiveId(controller)).toBe(getQuotes(controller)[0].id)
    })

    test('a slide with feedback stays quoted beside the next one', () => {
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Shorten the title'
      quoteSlide(controller, 12, 'Slide three')

      expect(getQuotes(controller).map(q => [q.creativeId, q.feedback])).toEqual([[11, 'Shorten the title'], [12, '']])
    })

    test('returning to a commented slide makes its quote active with its feedback', () => {
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Shorten the title'
      quoteSlide(controller, 12, 'Slide three')
      quoteSlide(controller, 11, 'Slide two')

      const quotes = getQuotes(controller)
      expect(quotes.map(q => q.creativeId)).toEqual([11])
      expect(getActiveId(controller)).toBe(quotes[0].id)
      expect(controller.textareaTarget.value).toBe('Shorten the title')
    })

    test('returning to a slide keeps the commented slide it leaves', () => {
      quoteSlide(controller, 11, 'Slide two')
      quoteSlide(controller, 12, 'Slide three')
      controller.textareaTarget.value = 'Add a diagram'
      quoteSlide(controller, 11, 'Slide two')

      const quotes = getQuotes(controller)
      expect(quotes.map(q => [q.creativeId, q.feedback])).toEqual([[12, 'Add a diagram'], [11, '']])
      expect(getActiveId(controller)).toBe(quotes[1].id)
      expect(controller.textareaTarget.value).toBe('')
    })

    test('keeps the overall comment when a slide quote takes over the textarea', () => {
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Shorten the title'
      controller._commitActiveQuote()
      controller.textareaTarget.value = 'Looks good overall'

      quoteSlide(controller, 11, 'Slide two')
      expect(controller.textareaTarget.value).toBe('Shorten the title')
      controller._commitActiveQuote()
      expect(controller.textareaTarget.value).toBe('Looks good overall')

      quoteSlide(controller, 12, 'Slide three')
      expect(controller.textareaTarget.value).toBe('')
      controller._commitActiveQuote()
      expect(controller.textareaTarget.value).toBe('Looks good overall')
    })

    test('a live slide update refreshes its untouched quote', () => {
      quoteSlide(controller, 11, 'Old text', { label: 'Slide 2', ancestorIds: [ '11' ] })
      quoteSlide(controller, 11, 'New text', { label: 'Slide 2b', ancestorIds: [ '11', '10' ] })

      expect(getQuotes(controller)).toEqual([
        expect.objectContaining({ creativeId: 11, text: 'New text', label: 'Slide 2b', ancestorIds: [ '11', '10' ] }),
      ])

      quoteSlide(controller, 11, 'Newer text')
      expect(getQuotes(controller)[0]).toEqual(expect.objectContaining({ text: 'Newer text', label: 'Slide 2b', ancestorIds: [ '11', '10' ] }))
    })

    test('a live slide update keeps the text that feedback was written about', () => {
      quoteSlide(controller, 11, 'Old text')
      controller.textareaTarget.value = 'Shorten the title'
      quoteSlide(controller, 11, 'New text')

      expect(getQuotes(controller).map(q => [q.text, q.feedback])).toEqual([[ 'Old text', 'Shorten the title' ]])
    })

    test('a live slide update leaves a picked passage alone', () => {
      quoteSlideSelection(controller, 11, 'Old', { kind: 'review' })
      quoteSlide(controller, 11, 'New text')

      expect(getQuotes(controller).map(q => q.text)).toEqual([ 'Old' ])
    })

    test('keeps quotes picked from chat messages', () => {
      controller.appendReviewQuote(42, 'A message')
      quoteSlide(controller, 11, 'Slide two')

      expect(getQuotes(controller).map(q => q.commentId || q.creativeId)).toEqual([42, 11])
    })
  })

  describe('quoteSlideSelection (part of a slide)', () => {
    const ranges = [ { id: 11, start: 0, end: 5, text: 'Slide' } ]

    test('takes the place of the slide quote still without feedback', () => {
      quoteSlide(controller, 11, 'Slide two')
      quoteSlideSelection(controller, 11, 'Slide', { label: 'Slide 2', ancestorIds: [ '11', '10' ], kind: 'question', ranges })

      expect(getQuotes(controller)).toEqual([
        expect.objectContaining({ creativeId: 11, text: 'Slide', type: 'question', label: 'Slide 2', ancestorIds: [ '11', '10' ], ranges }),
      ])
      expect(getActiveId(controller)).toBe(getQuotes(controller)[0].id)

      // Paging away keeps the pick; it is not a slide quote that gives way.
      quoteSlide(controller, 12, 'Slide three')
      expect(getQuotes(controller).map(q => q.text)).toEqual([ 'Slide', 'Slide three' ])
    })

    test('keeps a commented slide quote and other slides\' quotes', () => {
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Shorten it'
      quoteSlideSelection(controller, 11, 'two')

      expect(getQuotes(controller).map(q => [ q.text, q.feedback, q.type ])).toEqual([
        [ 'Slide two', 'Shorten it', 'review' ], [ 'two', '', 'review' ],
      ])
    })

    test('activates a pick it already shows instead of adding it again', () => {
      quoteSlideSelection(controller, 11, 'Slide')
      controller.textareaTarget.value = 'Why?'
      quoteSlide(controller, 12, 'Slide three')
      quoteSlideSelection(controller, 11, 'Slide')

      expect(getQuotes(controller).map(q => q.text)).toEqual([ 'Slide', 'Slide three' ])
      expect(getActiveId(controller)).toBe(getQuotes(controller)[0].id)
      expect(controller.textareaTarget.value).toBe('Why?')
    })

    test.each([
      [ 'review', 'question' ],
      [ 'question', 'review' ],
    ])('picking the same passage with another action turns its %s quote into a %s', (first, second) => {
      quoteSlideSelection(controller, 11, 'Slide', { kind: first })
      quoteSlideSelection(controller, 11, 'Slide', { kind: second })

      expect(getQuotes(controller).map(q => [ q.text, q.type ])).toEqual([ [ 'Slide', second ] ])
    })

    test('ignores a pick without slide or text', () => {
      quoteSlideSelection(controller, null, 'Slide')
      quoteSlideSelection(controller, 11, '')
      expect(getQuotes(controller)).toHaveLength(0)
    })
  })

  describe('auto focus on open', () => {
    test('passes the original opening control to deferred autofocus', async () => {
      const reset = jest.spyOn(controller, 'resetForm').mockImplementation(() => {})
      const openingControl = document.createElement('button')
      container.append(openingControl)
      openingControl.focus()
      controller.onPopupOpened({ creativeId: '123', canComment: true, openingControl })
      await new Promise(resolve => requestAnimationFrame(resolve))
      expect(document.activeElement).toBe(controller.textareaTarget)
      reset.mockRestore()
    })

    test('skips initial focus when popup opts out', () => {
      container.querySelector('#comments-popup').dataset.autoFocusOnOpen = 'false'
      const resetFormSpy = jest.spyOn(controller, 'resetForm').mockImplementation(() => {})
      const focusSpy = jest.spyOn(controller.textareaTarget, 'focus').mockImplementation(() => {})

      controller.onPopupOpened({ creativeId: '123', canComment: true })

      expect(focusSpy).not.toHaveBeenCalled()
      focusSpy.mockRestore()
      resetFormSpy.mockRestore()
    })

    test('skips initial focus on mobile even when autoFocusOnOpen is true', () => {
      container.querySelector('#comments-popup').dataset.autoFocusOnOpen = 'true'
      const resetFormSpy = jest.spyOn(controller, 'resetForm').mockImplementation(() => {})
      const focusSpy = jest.spyOn(controller.textareaTarget, 'focus').mockImplementation(() => {})
      const originalInnerWidth = window.innerWidth
      Object.defineProperty(window, 'innerWidth', { value: 760, configurable: true })

      controller.onPopupOpened({ creativeId: '123', canComment: true })

      expect(focusSpy).not.toHaveBeenCalled()
      Object.defineProperty(window, 'innerWidth', { value: originalInnerWidth, configurable: true })
      focusSpy.mockRestore()
      resetFormSpy.mockRestore()
    })
  })

  test('review popup clears the message selection before focusing the composer', () => {
    const comment = document.createElement('div')
    comment.dataset.commentId = '42'
    comment.innerHTML = '<div class="comment-content">Selected message</div>'
    container.querySelector('#comments-popup').appendChild(comment)
    const commentController = Object.create(CommentController.prototype)
    Object.defineProperty(commentController, 'element', { value: comment })
    commentController.findFormController = () => controller
    const selection = window.getSelection()
    const range = document.createRange()
    range.selectNodeContents(comment.firstElementChild)
    selection.removeAllRanges()
    selection.addRange(range)
    const clearSelection = jest.spyOn(selection, 'removeAllRanges')
    const focus = jest.spyOn(controller.textareaTarget, 'focus')
    controller.textareaTarget.scrollIntoView = jest.fn()

    try {
      commentController.showReviewPopup(comment.getBoundingClientRect(), selection.toString())
      commentController._quotePopup.popup.handleItemSelect(0)

      expect(getQuotes(controller)[0]).toMatchObject({
        commentId: '42',
        text: 'Selected message',
        type: 'review',
        ranges: [],
      })
      expect(selection.toString()).toBe('')
      expect(clearSelection).toHaveBeenCalledTimes(1)
      expect(focus).toHaveBeenCalled()
      // In WebKit, clearing ranges after focus removes the textarea's typing caret.
      expect(clearSelection.mock.invocationCallOrder[0]).toBeLessThan(focus.mock.invocationCallOrder[0])
      expect(document.activeElement).toBe(controller.textareaTarget)
    } finally {
      commentController.hideReviewPopup()
      commentController._quotePopup?.destroy()
      clearSelection.mockRestore()
      focus.mockRestore()
    }
  })

  describe('review / ask popup on a chat message', () => {
    let comment
    let commentController

    beforeEach(() => {
      const popupEl = container.querySelector('#comments-popup')
      popupEl.dataset.reviewButtonText = 'Revise'
      popupEl.dataset.askButtonText = 'Ask it'
      comment = document.createElement('div')
      comment.dataset.commentId = '42'
      comment.innerHTML = '<div class="comment-content">Selected message</div>'
      popupEl.appendChild(comment)
      commentController = Object.create(CommentController.prototype)
      Object.defineProperty(commentController, 'element', { value: comment })
      commentController.findFormController = () => controller
      controller.textareaTarget.scrollIntoView = jest.fn()
    })

    afterEach(() => {
      commentController._quotePopup?.destroy()
    })

    test('renders Review and Ask items inside the comments popup', () => {
      commentController.showReviewPopup({ left: 0, right: 10, top: 0, bottom: 10, width: 10 }, 'Selected message')

      const popupEl = container.querySelector('#comments-popup .quote-selection-popup')
      expect(popupEl).not.toBeNull()
      expect(popupEl.style.display).toBe('block')
      const items = [...popupEl.querySelectorAll('li')].map(li => li.textContent)
      expect(items).toEqual(['Revise', 'Ask it'])
    })

    function withTopics(topics) {
      const application = { getControllerForElementAndIdentifier: jest.fn(() => topics) }
      Object.defineProperty(commentController, 'application', { value: application })
      return application
    }

    test('starts a sub-topic from the message button without a selection', () => {
      const startSubTopic = jest.fn()
      withTopics({ startSubTopic })
      commentController.startSubTopic()
      expect(startSubTopic).toHaveBeenCalledWith('42', undefined, { ranges: undefined })
    })

    test('offers Sub-topic for a message a sub-topic can start from, and starts it with the selection', () => {
      const startSubTopic = jest.fn()
      const application = withTopics({ startSubTopic })
      commentController.element.dataset.subTopicStartable = 'true'
      commentController._pendingQuoteRanges = [{ id: 42, start: 0, end: 8 }]

      commentController.showReviewPopup({ left: 0, right: 10, top: 0, bottom: 10, width: 10 }, 'Selected message')
      const items = container.querySelectorAll('.quote-selection-popup li')
      expect([...items].map(li => li.textContent)).toEqual(['Revise', 'Ask it', 'Sub-topic'])
      items[2].click()

      expect(application.getControllerForElementAndIdentifier)
        .toHaveBeenCalledWith(container.querySelector('#comments-popup'), 'comments--topics')
      expect(startSubTopic).toHaveBeenCalledWith('42', 'Selected message', { ranges: [{ id: 42, start: 0, end: 8 }] })
      expect(getQuotes(controller)).toHaveLength(0)
      expect(container.querySelector('.quote-selection-popup').style.display).toBe('none')
    })

    test('picking Sub-topic without a topic strip adds no quote', () => {
      withTopics(null)
      commentController.element.dataset.subTopicStartable = 'true'
      commentController.showReviewPopup({ left: 0, right: 10, top: 0, bottom: 10, width: 10 }, 'Selected message')

      expect(() => container.querySelectorAll('.quote-selection-popup li')[2].click()).not.toThrow()
      expect(getQuotes(controller)).toHaveLength(0)
    })

    test('a pick without a composer is dropped', () => {
      commentController.findFormController = () => null
      commentController.showReviewPopup({ left: 0, right: 10, top: 0, bottom: 10, width: 10 }, 'Selected message')

      expect(() => container.querySelectorAll('.quote-selection-popup li')[0].click()).not.toThrow()
    })

    test('reuses one popup across selections', () => {
      commentController.showReviewPopup({ left: 0, right: 10, top: 0, bottom: 10, width: 10 }, 'one')
      const first = commentController._quotePopup
      commentController.showReviewPopup({ left: 0, right: 10, top: 0, bottom: 10, width: 10 }, 'two')
      expect(commentController._quotePopup).toBe(first)
      expect(container.querySelectorAll('.quote-selection-popup')).toHaveLength(1)
    })

    test('picking Ask adds a question quote for the message', () => {
      commentController.showReviewPopup({ left: 0, right: 10, top: 0, bottom: 10, width: 10 }, 'Selected message')
      container.querySelectorAll('.quote-selection-popup li')[1].click()

      expect(getQuotes(controller)).toHaveLength(1)
      expect(getQuotes(controller)[0]).toMatchObject({ commentId: '42', text: 'Selected message', type: 'question', creativeId: null })
      expect(controller.quotedCommentIdTarget.value).toBe('42')
      expect(commentController._quotePopup.element.style.display).toBe('none')
      expect(controller.submitTarget.getAttribute('aria-label')).toBe('Send question')
    })

    test('pickQuoteAction without a form controller only clears the selection and hides', () => {
      commentController.findFormController = () => null
      commentController.showReviewPopup({ left: 0, right: 10, top: 0, bottom: 10, width: 10 }, 'Selected message')
      commentController.pickQuoteAction('review')

      expect(getQuotes(controller)).toHaveLength(0)
      expect(commentController._quotePopup.element.style.display).toBe('none')
    })

    test('falls back to document.body when not inside the comments popup', () => {
      const loose = document.createElement('div')
      loose.dataset.commentId = '7'
      document.body.appendChild(loose)
      const looseController = Object.create(CommentController.prototype)
      Object.defineProperty(looseController, 'element', { value: loose })
      looseController.findFormController = () => controller
      try {
        looseController.showReviewPopup({ left: 0, right: 10, top: 0, bottom: 10, width: 10 }, 'loose')
        const el = looseController._quotePopup.element
        expect(el.parentElement).toBe(document.body)
        expect([...el.querySelectorAll('li')].map(li => li.textContent)).toEqual(['Review', 'Ask'])
      } finally {
        looseController._quotePopup.destroy()
        loose.remove()
      }
    })

    test('disconnect removes the popup element', () => {
      commentController.showReviewPopup({ left: 0, right: 10, top: 0, bottom: 10, width: 10 }, 'Selected message')
      const el = commentController._quotePopup.element
      commentController.disconnect()
      expect(el.isConnected).toBe(false)
      expect(commentController._quotePopup).toBeNull()
      expect(() => commentController.disconnect()).not.toThrow()
    })

    test('mouseup on a message selection shows the popup', () => {
      const raf = jest.spyOn(window, 'requestAnimationFrame').mockImplementation((cb) => { cb(0); return 1 })
      const hadRect = 'getBoundingClientRect' in Range.prototype
      if (!hadRect) Range.prototype.getBoundingClientRect = () => ({ left: 0, right: 0, top: 0, bottom: 0, width: 0 })
      try {
        const range = document.createRange()
        range.selectNodeContents(comment.querySelector('.comment-content'))
        window.getSelection().removeAllRanges()
        window.getSelection().addRange(range)

        const unwatch = watchMessageSelection(commentController)
        document.dispatchEvent(new Event('mouseup'))

        expect(commentController._pendingQuoteText).toBe('Selected message')
        expect(commentController._pendingQuoteRanges).toEqual([{ id: 42, start: 0, end: 16, text: 'Selected message' }])
        expect(commentController._quotePopup.element.style.display).toBe('block')

        // Stopped, a mouseup no longer reaches the message.
        unwatch()
        commentController._pendingQuoteText = null
        document.dispatchEvent(new Event('mouseup'))
        expect(commentController._pendingQuoteText).toBeNull()
      } finally {
        window.getSelection().removeAllRanges()
        if (!hadRect) delete Range.prototype.getBoundingClientRect
        raf.mockRestore()
      }
    })

    describe('touch selection', () => {
      const selectionRect = { left: 5, right: 45, top: 100, bottom: 120, width: 40 }
      let hadRect

      // What the touch selection watcher runs once a selection has settled.
      function settleTouchSelection() {
        commentController.offerReviewPopup({ offset: TOUCH_HANDLE_CLEARANCE })
      }

      function select(node) {
        const range = document.createRange()
        range.selectNodeContents(node)
        window.getSelection().removeAllRanges()
        window.getSelection().addRange(range)
      }

      beforeEach(() => {
        hadRect = 'getBoundingClientRect' in Range.prototype
        if (!hadRect) Range.prototype.getBoundingClientRect = () => selectionRect
        else jest.spyOn(Range.prototype, 'getBoundingClientRect').mockReturnValue(selectionRect)
      })

      afterEach(() => {
        window.getSelection().removeAllRanges()
        if (!hadRect) delete Range.prototype.getBoundingClientRect
        jest.restoreAllMocks()
      })

      test('a settled touch selection shows the popup clear of the selection handles', () => {
        select(comment.querySelector('.comment-content'))
        settleTouchSelection()

        expect(commentController._pendingQuoteText).toBe('Selected message')
        expect(commentController._pendingQuoteRanges).toEqual([{ id: 42, start: 0, end: 16, text: 'Selected message' }])
        const el = commentController._quotePopup.element
        expect(el.style.display).toBe('block')
        // 24px under the selection for the handles, on top of the popup's own gap.
        expect(commentController._quotePopup.popup._anchorRect).toMatchObject({ top: 144, bottom: 148 })
      })

      test('a selection outside the message leaves an open popup alone', () => {
        commentController.showReviewPopup(selectionRect, 'Selected message')
        select(container.querySelector('button'))
        settleTouchSelection()
        // The tap on the popup cleared the selection before it landed.
        window.getSelection().removeAllRanges()
        settleTouchSelection()

        expect(commentController._quotePopup.element.style.display).toBe('block')
        expect(commentController._pendingQuoteText).toBe('Selected message')
      })

      test('connect watches touch selections until disconnect', async () => {
        application.register('comment', CommentController)
        const message = document.createElement('div')
        message.dataset.controller = 'comment'
        message.dataset.commentId = '43'
        message.innerHTML = '<div class="comment-content" data-rendered="true">Touched message</div>'
        container.querySelector('#comments-popup').appendChild(message)
        await new Promise((resolve) => setTimeout(resolve, 20))
        const connected = application.getControllerForElementAndIdentifier(message, 'comment')

        jest.useFakeTimers()
        try {
          const touch = new Event('pointerdown', { bubbles: true })
          touch.pointerType = 'touch'
          message.dispatchEvent(touch)
          select(message.querySelector('.comment-content'))
          document.dispatchEvent(new Event('selectionchange'))
          jest.advanceTimersByTime(300)

          expect(connected._pendingQuoteText).toBe('Touched message')
          expect(connected._quotePopup.element.style.display).toBe('block')

          connected.disconnect()
          connected._pendingQuoteText = null
          document.dispatchEvent(new Event('selectionchange'))
          jest.advanceTimersByTime(300)
          expect(connected._pendingQuoteText).toBeNull()
        } finally {
          jest.useRealTimers()
          message.remove()
        }
      })
    })

    test('hideReviewPopup is safe before any popup exists', () => {
      expect(() => commentController.hideReviewPopup()).not.toThrow()
    })
  })

  describe('appendReviewQuote', () => {
    test('adds a review quote chip', () => {
      controller.appendReviewQuote(42, 'Hello world')

      expect(getQuotes(controller)).toHaveLength(1)
      expect(getQuotes(controller)[0]).toMatchObject({
        commentId: 42,
        text: 'Hello world',
        type: 'review',
        feedback: '',
      })
      expect(container.querySelectorAll('.review-quote-chip')).toHaveLength(1)
    })

    test('sets active quote id', () => {
      controller.appendReviewQuote(1, 'text')
      expect(getActiveId(controller)).toBe(getQuotes(controller)[0].id)
    })

    test('saves previous active quote feedback', () => {
      controller.appendReviewQuote(1, 'first')
      controller.textareaTarget.value = 'feedback for first'
      controller.appendReviewQuote(2, 'second')

      expect(getQuotes(controller)[0].feedback).toBe('feedback for first')
      expect(getQuotes(controller)[1].feedback).toBe('')
      expect(controller.textareaTarget.value).toBe('')
    })

    test('sets placeholder to feedback prompt', () => {
      controller.appendReviewQuote(1, 'text')
      expect(controller.textareaTarget.placeholder).toBe('Write feedback for this quote...')
    })

    test('ignores empty text', () => {
      controller.appendReviewQuote(1, '')
      expect(getQuotes(controller)).toHaveLength(0)
    })

    test('ignores null text', () => {
      controller.appendReviewQuote(1, null)
      expect(getQuotes(controller)).toHaveLength(0)
    })

    test('accumulates multiple quotes', () => {
      controller.appendReviewQuote(1, 'first')
      controller.appendReviewQuote(2, 'second')
      controller.appendReviewQuote(3, 'third')

      expect(getQuotes(controller)).toHaveLength(3)
      expect(container.querySelectorAll('.review-quote-chip')).toHaveLength(3)
    })
  })

  describe('_commitActiveQuote', () => {
    test('highlights all quotes in the summary and only the selected one while editing', () => {
      const highlighted = () => Array.from(
        container.querySelectorAll('.review-quote-chip--highlighted .review-quote-chip-text'),
        el => el.textContent
      )
      controller.appendReviewQuote(1, 'First')
      expect(highlighted()).toEqual(['First'])
      controller.textareaTarget.value = 'Feedback'
      controller._commitActiveQuote()
      expect(highlighted()).toEqual(['First'])
      expect(container.querySelector('.review-quote-chip-feedback').textContent).toContain('Feedback')

      controller.appendReviewQuote(2, 'Second')
      expect(highlighted()).toEqual(['Second'])
      controller.textareaTarget.value = 'More feedback'
      controller._commitActiveQuote()
      expect(highlighted()).toEqual(['First', 'Second'])
      container.querySelector('.review-quote-chip-text').click()
      expect(highlighted()).toEqual(['First'])
    })

    test('saves feedback and deactivates', () => {
      controller.appendReviewQuote(1, 'text')
      controller.textareaTarget.value = 'my feedback'
      controller._commitActiveQuote()

      expect(getQuotes(controller)[0].feedback).toBe('my feedback')
      expect(getActiveId(controller)).toBeNull()
      expect(controller.textareaTarget.value).toBe('')
      expect(controller.textareaTarget.placeholder).toBe('Overall comment (optional)...')
    })
  })

  describe('_updateSubmitButton', () => {
    test('default state when no quotes', () => {
      controller._updateSubmitButton()
      expect(controller.submitTarget.dataset.submitMode).toBeUndefined()
    })

    test('"+ Add" when active review quote', () => {
      controller.appendReviewQuote(1, 'text')
      expect(controller.submitTarget.getAttribute('aria-label')).toBe('+ Add')
      expect(controller.submitTarget.dataset.submitMode).toBe('add')
    })

    test('"Send question" when active question quote', () => {
      controller.appendReviewQuote(1, 'text')
      controller._reviewStore.toggleType(getQuotes(controller)[0].id)
      controller._updateSubmitButton()
      expect(controller.submitTarget.getAttribute('aria-label')).toBe('Send question')
    })

    test('"Send review" when all quotes committed', () => {
      controller.appendReviewQuote(1, 'text')
      controller._commitActiveQuote()
      expect(controller.submitTarget.getAttribute('aria-label')).toBe('Send review')
    })
  })

  describe('submit button keeps its content in every mode', () => {
    const expectMode = (mode, label) => {
      const button = controller.submitTarget
      expect(button.textContent).toBe('Send')
      expect(button.dataset.submitMode).toBe(mode)
      expect(button.getAttribute('aria-label')).toBe(label)
      expect(button.getAttribute('title')).toBe(label)
    }

    test('editing labels the button and reset clears it', () => {
      controller.element.dataset.updateCommentText = 'Update Comment'
      jest.spyOn(controller, 'clearImageAttachments').mockImplementation(() => {})
      controller.startEditing({ id: 7, content: 'old', private: false })
      expectMode('edit', 'Update Comment')

      controller.resetForm()
      expectMode(undefined, null)
    })

    test('review modes label the button and clear when quotes are gone', () => {
      controller.appendReviewQuote(1, 'text')
      expectMode('add', '+ Add')
      controller._commitActiveQuote()
      expectMode('send-review', 'Send review')

      controller._reviewStore.clear()
      controller._updateSubmitButton()
      expectMode(undefined, null)
    })

    test('inbox reply labels the button and leaving the System topic clears it', () => {
      controller._isInbox = true
      controller.currentTopicId = controller._systemTopicId = 10
      controller._updateInboxReplyMode()
      expectMode('inbox-reply', 'Reply')

      controller.currentTopicId = 11
      controller._updateInboxReplyMode()
      expectMode(undefined, null)
    })
  })

  describe('_buildReviewContent (via store.buildContent)', () => {
    test('builds markdown from review quotes with feedback', () => {
      controller.appendReviewQuote(1, 'line one')
      controller.textareaTarget.value = 'good'
      controller._commitActiveQuote()
      controller.textareaTarget.value = ''

      const content = controller._reviewStore.buildContent(controller.textareaTarget.value)
      expect(content).toContain('> line one')
      expect(content).toContain('good')
    })

    test('blank line between quotes prevents blockquote merging', () => {
      controller.appendReviewQuote(1, 'first')
      controller._commitActiveQuote()
      controller.appendReviewQuote(2, 'second')
      controller._commitActiveQuote()
      controller.textareaTarget.value = ''

      const content = controller._reviewStore.buildContent(controller.textareaTarget.value)
      const lines = content.split('\n')
      const firstIdx = lines.indexOf('> first')
      const secondIdx = lines.indexOf('> second')
      expect(secondIdx).toBeGreaterThan(firstIdx + 1)
      expect(lines[firstIdx + 1]).toBe('')
    })

    test('summary after --- separator', () => {
      controller.appendReviewQuote(1, 'quoted')
      controller.textareaTarget.value = 'fix'
      controller._commitActiveQuote()

      const content = controller._reviewStore.buildContent('overall good')
      expect(content).toContain('---')
      expect(content).toContain('overall good')
    })

    test('no summary: no --- separator', () => {
      controller.appendReviewQuote(1, 'quoted')
      controller.textareaTarget.value = 'fix'
      controller._commitActiveQuote()

      const content = controller._reviewStore.buildContent('')
      expect(content).not.toContain('---')
    })

    test('question type uses ❓ prefix', () => {
      controller.appendReviewQuote(1, 'why?')
      controller._reviewStore.toggleType(getQuotes(controller)[0].id)
      controller._commitActiveQuote()
      controller.textareaTarget.value = ''

      const content = controller._reviewStore.buildContent(controller.textareaTarget.value)
      expect(content).toContain('> ❓ why?')
    })
  })

  describe('type toggle', () => {
    test('toggles between review and question', () => {
      controller.appendReviewQuote(1, 'text')
      expect(getQuotes(controller)[0].type).toBe('review')

      container.querySelector('.review-quote-type-toggle').click()
      expect(getQuotes(controller)[0].type).toBe('question')

      container.querySelector('.review-quote-type-toggle').click()
      expect(getQuotes(controller)[0].type).toBe('review')
    })

    test('updates button text on toggle', () => {
      controller.appendReviewQuote(1, 'text')
      expect(controller.submitTarget.getAttribute('aria-label')).toBe('+ Add')

      container.querySelector('.review-quote-type-toggle').click()
      expect(controller.submitTarget.getAttribute('aria-label')).toBe('Send question')
    })
  })

  describe('chip removal', () => {
    test('resets UI when last chip removed', () => {
      controller.appendReviewQuote(1, 'text')
      container.querySelector('.review-quote-chip-remove').click()

      expect(getQuotes(controller)).toHaveLength(0)
      expect(getActiveId(controller)).toBeNull()
      expect(controller.textareaTarget.placeholder).toBe('Type a message · @ Mention · $ Prompt · / Command')
      expect(container.querySelector('.review-quotes-container').style.display).toBe('none')
    })

    test('preserves other quotes', () => {
      controller.appendReviewQuote(1, 'first')
      controller._commitActiveQuote()
      controller.appendReviewQuote(2, 'second')
      controller._commitActiveQuote()

      container.querySelectorAll('.review-quote-chip-remove')[0].click()

      expect(getQuotes(controller)).toHaveLength(1)
      expect(getQuotes(controller)[0].text).toBe('second')
    })
  })

  describe('cancelQuote', () => {
    test('clears all review state', () => {
      controller.appendReviewQuote(1, 'text')
      controller.cancelQuote()

      expect(getQuotes(controller)).toHaveLength(0)
      expect(getActiveId(controller)).toBeNull()
      expect(controller.textareaTarget.placeholder).toBe('Type a message · @ Mention · $ Prompt · / Command')
    })
  })

  describe('chip click - feedback editing', () => {
    test('clicking committed chip loads its feedback', () => {
      controller.appendReviewQuote(1, 'first')
      controller.textareaTarget.value = 'feedback1'
      controller._commitActiveQuote()
      controller.appendReviewQuote(2, 'second')
      controller._commitActiveQuote()

      container.querySelectorAll('.review-quote-chip-text')[0].click()

      expect(getActiveId(controller)).toBe(getQuotes(controller)[0].id)
      expect(controller.textareaTarget.value).toBe('feedback1')
    })

    test('switching chips saves current feedback', () => {
      controller.appendReviewQuote(1, 'first')
      controller.textareaTarget.value = 'fb1'
      controller._commitActiveQuote()
      controller.appendReviewQuote(2, 'second')
      controller.textareaTarget.value = 'fb2'
      controller._commitActiveQuote()

      // Click first chip
      container.querySelectorAll('.review-quote-chip-text')[0].click()
      // Type new feedback
      controller.textareaTarget.value = 'fb1-updated'
      // Click second chip
      container.querySelectorAll('.review-quote-chip-text')[1].click()

      expect(getQuotes(controller)[0].feedback).toBe('fb1-updated')
      expect(controller.textareaTarget.value).toBe('fb2')
    })
  })

  describe('active chip re-click - programmatic scroll', () => {
    // Re-clicking the active chip scrolls its quoted comment into view. That is a
    // programmatic list scroll, so it must drop the prev-message anchor the same way
    // scrollToBottom/highlightComment do — otherwise a stale anchor inside the corridor
    // survives and the next previous-message click skips the comment now in view.
    test('re-clicking the active chip notifies the list of a programmatic scroll', () => {
      const commentEl = document.createElement('div')
      commentEl.setAttribute('data-comment-id', '1')
      commentEl.scrollIntoView = jest.fn() // jsdom has no scrollIntoView
      document.body.appendChild(commentEl)

      const notifyProgrammaticScroll = jest.fn()
      jest
        .spyOn(controller, 'listController', 'get')
        .mockReturnValue({ notifyProgrammaticScroll })

      controller.appendReviewQuote(1, 'first') // freshly appended quote is active
      container.querySelector('.review-quote-chip-text').click()

      expect(commentEl.scrollIntoView).toHaveBeenCalled()
      expect(notifyProgrammaticScroll).toHaveBeenCalled()

      commentEl.remove()
    })
  })

  describe('returning to ordinary messages', () => {
    test('removing the final quote clears hidden quote metadata', () => {
      controller.appendReviewQuote(42, 'Previous message')
      controller.quotedTextTarget.value = 'Previous message'
      container.querySelector('.review-quote-chip-remove').click()

      const body = new FormData(controller.formTarget)
      expect(body.get('comment[quoted_comment_id]')).toBe('')
      expect(body.get('comment[quoted_text]')).toBe('')
    })
  })

  describe('document-mode (creative) quotes', () => {
    let creativeSeq = 0
    let fetchMock
    let originalFetch
    let meta
    let tree

    beforeEach(() => {
      fetchMock = jest.fn(() => new Promise(() => {}))
      originalFetch = global.fetch
      global.fetch = fetchMock
      meta = document.createElement('meta')
      meta.name = 'csrf-token'
      meta.content = 'token'
      document.head.appendChild(meta)
      tree = document.createElement('div')
      tree.innerHTML = `
        <creative-tree-row creative-id="10"><div class="creative-content">Root</div></creative-tree-row>
        <creative-tree-row creative-id="11" parent-id="10"><div class="creative-content">Child A</div></creative-tree-row>
        <creative-tree-row creative-id="12" parent-id="10"><div class="creative-content">Child B</div></creative-tree-row>
      `
      document.body.appendChild(tree)
      // Sends never settle here, so each test uses its own creative to stay
      // clear of the module-level in-flight guard.
      controller.creativeId = `doc-${++creativeSeq}`
    })

    afterEach(() => {
      global.fetch = originalFetch
      meta.remove()
      tree.remove()
    })

    test('appendReviewQuote keeps creative quotes apart from the quoted message id', () => {
      controller.appendReviewQuote(42, 'Child A', { type: 'question', creativeId: '11', label: 'Child A' })

      expect(getQuotes(controller)[0]).toMatchObject({ commentId: null, creativeId: '11', label: 'Child A', type: 'question' })
      expect(controller.quotedCommentIdTarget.value).toBe('')
    })

    test('review send carries the common ancestor creative and first quote text, not a message id', () => {
      controller.appendReviewQuote(99, 'message text')
      controller._commitActiveQuote()
      controller.appendReviewQuote(null, 'Child A', { creativeId: '11', label: 'Child A' })
      controller.textareaTarget.value = 'shorten'
      controller._commitActiveQuote()
      controller.appendReviewQuote(null, 'Child B', { creativeId: '12', label: 'Child B', ranges: [{ id: 12, start: 0, end: 7 }] })
      controller._commitActiveQuote()
      expect(controller.quotedCommentIdTarget.value).toBe('99')

      controller.handleSend({ preventDefault: jest.fn() })

      expect(fetchMock).toHaveBeenCalledTimes(1)
      const body = fetchMock.mock.calls[0][1].body
      expect(body.get('comment[review_type]')).toBe('review')
      expect(body.get('comment[quoted_creative_id]')).toBe('10')
      expect(body.get('comment[quoted_text]')).toBe('Child A')
      expect(body.has('comment[quoted_comment_id]')).toBe(false)
      expect(controller.textareaTarget.value).toContain('> Child A')
      expect(controller._pendingCreativeQuote).toBeNull()
      // Every quote's source, in the order the quotes appear in the message.
      expect(JSON.parse(body.get('comment[quote_anchors]'))).toEqual([
        { kind: 'comment', text: 'message text', ranges: [] },
        // Each creative quote keeps its own creative, not the common ancestor (10).
        { kind: 'creative', text: 'Child A', ranges: [], id: '11' },
        { kind: 'creative', text: 'Child B', ranges: [{ id: 12, start: 0, end: 7 }], id: '12' },
      ])
    })

    test('review send of message quotes only keeps quoted_comment_id', () => {
      controller.appendReviewQuote(99, 'message text')
      controller._commitActiveQuote()

      controller.handleSend({ preventDefault: jest.fn() })

      const body = fetchMock.mock.calls[0][1].body
      expect(body.get('comment[review_type]')).toBe('review')
      expect(body.get('comment[quoted_comment_id]')).toBe('99')
      expect(body.has('comment[quoted_creative_id]')).toBe(false)
    })

    test('question send of a creative quote carries quoted_creative_id and quoted_text', () => {
      controller._sendQuestionQuote({
        id: 'q1', commentId: null, creativeId: '11', text: 'Child A', type: 'question', feedback: 'Why?',
        ranges: [{ id: 11, start: 0, end: 7 }],
      })

      const body = fetchMock.mock.calls[0][1].body
      expect(JSON.parse(body.get('comment[quote_anchors]')))
        .toEqual([{ kind: 'creative', text: 'Child A', ranges: [{ id: 11, start: 0, end: 7 }], id: '11' }])
      expect(body.get('comment[review_type]')).toBe('question')
      expect(body.get('comment[quoted_creative_id]')).toBe('11')
      expect(body.get('comment[quoted_text]')).toBe('Child A')
      expect(body.has('comment[quoted_comment_id]')).toBe(false)
    })

    test('chip shows the document source label using data-creative-quote-prefix', () => {
      container.querySelector('#comments-popup').dataset.creativeQuotePrefix = 'Document'
      controller.appendReviewQuote(null, 'Child A', { creativeId: '11', label: 'Child A' })

      const source = container.querySelector('.review-quote-chip-text .review-quote-chip-source')
      expect(source.textContent).toBe('📄 Document: Child A')
      expect(source.title).toBe('Child A')
    })

    test('chip source label without a label shows only the prefix', () => {
      controller.appendReviewQuote(null, 'Child A', { creativeId: '11' })

      const source = container.querySelector('.review-quote-chip-source')
      expect(source.textContent).toBe('📄 Doc')
      expect(source.title).toBe('')
    })

    test('message chips have no source label', () => {
      controller.appendReviewQuote(1, 'message')
      expect(container.querySelector('.review-quote-chip-source')).toBeNull()
    })

    test('clicking the active creative chip scrolls to its creative row', () => {
      jest.useFakeTimers()
      try {
        const row = tree.querySelector('[creative-id="11"]')
        row.scrollIntoView = jest.fn()
        controller.appendReviewQuote(null, 'Child A', { creativeId: '11', label: 'Child A' })

        container.querySelector('.review-quote-chip-text').click()

        expect(row.scrollIntoView).toHaveBeenCalledWith({ behavior: 'smooth', block: 'center' })
        expect(row.classList.contains('creative-quote-highlight')).toBe(true)
        jest.advanceTimersByTime(2000)
        expect(row.classList.contains('creative-quote-highlight')).toBe(false)
      } finally {
        jest.useRealTimers()
      }
    })
  })

  describe('slide quotes while editing a message or running a command', () => {
    let fetchMock
    let originalFetch
    let meta

    beforeEach(() => {
      fetchMock = jest.fn(() => Promise.resolve({ ok: true, text: () => Promise.resolve('') }))
      originalFetch = global.fetch
      global.fetch = fetchMock
      meta = document.createElement('meta')
      meta.name = 'csrf-token'
      meta.content = 'token'
      document.head.appendChild(meta)
      controller.creativeId = '123'
      controller.textareaTarget.name = 'comment[content]'
      // jsdom's file input rejects the test DataTransfer stub.
      controller.clearImageAttachments = jest.fn()
    })

    afterEach(() => {
      global.fetch = originalFetch
      meta.remove()
    })

    const settle = () => new Promise((resolve) => setTimeout(resolve, 0))

    test.each(['touch', 'pen', 'mouse'])('one %s tap adds feedback without sending the review', async (pointerType) => {
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Too long'
      const button = controller.submitTarget
      button.dispatchEvent(Object.assign(new Event('pointerup'), { pointerType }))
      if (pointerType === 'touch') button.dispatchEvent(new Event('touchend', { cancelable: true }))
      expect(controller._reviewStore.hasActive).toBe(true)

      button.click()
      expect(getQuotes(controller)[0].feedback).toBe('Too long')
      expect(fetchMock).not.toHaveBeenCalled()

      button.click()
      expect(fetchMock).toHaveBeenCalledTimes(1)
      expect(fetchMock.mock.calls[0][1].body.get('comment[review_type]')).not.toBeNull()
      await settle()
    })

    test('an edit goes out as typed and the slide quote comes back after it', async () => {
      const resumed = jest.fn()
      controller.element.addEventListener('comments--form:review-resumed', resumed)
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Shorten the title'

      controller.startEditing({ id: 7, content: 'Old message' })
      expect(getQuotes(controller)).toHaveLength(0)
      expect(controller.textareaTarget.value).toBe('Old message')

      quoteSlide(controller, 12, 'Slide three')
      quoteSlideSelection(controller, 12, 'three')
      expect(getQuotes(controller)).toHaveLength(0)
      expect(controller.textareaTarget.value).toBe('Old message')

      controller.textareaTarget.value = 'Edited message'
      controller.handleSend(new Event('click'))
      const body = fetchMock.mock.calls[0][1].body
      expect(body.get('comment[content]')).toBe('Edited message')
      expect(body.get('comment[review_type]')).toBeNull()
      await settle()

      expect(getQuotes(controller).map(q => [q.creativeId, q.feedback])).toEqual([[11, 'Shorten the title']])
      expect(controller.textareaTarget.value).toBe('Shorten the title')
      expect(resumed).toHaveBeenCalledTimes(1)
    })

    test('starting an edit leaves the ordinary saved draft alone', () => {
      window.localStorage.clear()
      chatDrafts.set('123', 'ordinary draft')
      controller._drafts._activeDraftKey = '123'
      controller.textareaTarget.value = 'ordinary draft' // restored when the chat opened
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Shorten the title'

      controller.startEditing({ id: 7, content: 'Old message' })
      controller._flushDraftSave()

      expect(chatDrafts.get('123')).toBe('ordinary draft')
      controller.handleCancel(new Event('click'))
      expect(chatDrafts.get('123')).toBe('ordinary draft')
      expect(getQuotes(controller).map(q => q.feedback)).toEqual(['Shorten the title'])
    })

    test('paging past an unused slide quote leaves the ordinary saved draft alone', () => {
      window.localStorage.clear()
      chatDrafts.set('123', 'ordinary draft')
      controller._drafts._activeDraftKey = '123'
      controller.textareaTarget.value = 'ordinary draft' // restored when the chat opened
      quoteSlide(controller, 11, 'Slide two')

      quoteSlide(controller, 12, 'Slide three')
      controller._flushDraftSave()

      expect(chatDrafts.get('123')).toBe('ordinary draft')
      expect(getQuotes(controller).map(q => q.creativeId)).toEqual([12])
      expect(container.querySelectorAll('.review-quote-chip')).toHaveLength(1)
    })

    test('picking a passage in place of the unused slide quote leaves the ordinary saved draft alone', () => {
      window.localStorage.clear()
      chatDrafts.set('123', 'ordinary draft')
      controller._drafts._activeDraftKey = '123'
      controller.textareaTarget.value = 'ordinary draft'
      quoteSlide(controller, 11, 'Slide two')

      quoteSlideSelection(controller, 11, 'two', { kind: 'question' })
      controller._flushDraftSave()

      expect(chatDrafts.get('123')).toBe('ordinary draft')
      expect(getQuotes(controller).map(q => [q.text, q.type])).toEqual([['two', 'question']])
    })

    test('picking the whole unused slide text replaces its quote with a passage quote', () => {
      quoteSlide(controller, 11, 'Slide two')

      quoteSlideSelection(controller, 11, 'Slide two', { kind: 'question' })

      expect(getQuotes(controller).map(q => [q.text, q.type])).toEqual([['Slide two', 'question']])
    })

    test('cancelling an edit brings the slide quote back', () => {
      quoteSlide(controller, 11, 'Slide two')
      controller.startEditing({ id: 7, content: 'Old message' })

      controller.handleCancel(new Event('click'))

      expect(getQuotes(controller).map(q => q.creativeId)).toEqual([11])
      expect(controller.editingId).toBeNull()
    })

    test('a command goes out on its own and the slide quote waits for it', async () => {
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = '/tool_name arg'

      const event = new Event('click')
      event.commandSubmissionId = 'cmd-1'
      controller.handleSend(event)

      const body = fetchMock.mock.calls[0][1].body
      expect(body.get('comment[content]')).toBe('/tool_name arg')
      expect(body.get('comment[review_type]')).toBeNull()
      expect(getQuotes(controller)).toHaveLength(0)
      await settle()

      expect(getQuotes(controller).map(q => q.creativeId)).toEqual([11])
    })

    test('a typed command leaves the ordinary saved draft alone', async () => {
      window.localStorage.clear()
      chatDrafts.set('123', 'ordinary draft')
      controller._drafts._activeDraftKey = '123'
      controller.textareaTarget.value = 'ordinary draft' // restored when the chat opened
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = '/compress'

      controller.handleSend(new Event('click'))
      expect(fetchMock.mock.calls[0][1].body.get('comment[content]')).toBe('/compress')
      await settle()

      expect(chatDrafts.get('123')).toBe('ordinary draft')
      expect(getQuotes(controller).map(q => q.creativeId)).toEqual([11])
    })

    const sendFromCommandMenu = (feedback, command) => {
      // command_menu.js: the argument form stashes what the box held, then
      // swaps the command in and clicks send.
      controller.textareaTarget.dispatchEvent(new CustomEvent('comments--form:stash-draft', {
        bubbles: true,
        detail: { draft: feedback },
      }))
      controller.textareaTarget.value = command
      const event = new Event('click')
      event.commandSubmissionId = 'cmd-1'
      controller.handleSend(event)
    }

    test('slide feedback stashed by the command menu comes back after the command', async () => {
      window.localStorage.clear()
      chatDrafts.set('123', 'ordinary draft')
      controller._drafts._activeDraftKey = '123'
      controller.textareaTarget.value = 'ordinary draft' // restored when the chat opened
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Too long'

      sendFromCommandMenu('Too long', '/tool_name arg')
      expect(fetchMock.mock.calls[0][1].body.get('comment[content]')).toBe('/tool_name arg')
      await settle()

      expect(getQuotes(controller).map(q => [q.creativeId, q.feedback])).toEqual([[11, 'Too long']])
      expect(controller.textareaTarget.value).toBe('Too long')
      expect(chatDrafts.get('123')).toBe('ordinary draft')
    })

    test('slide feedback stashed by the command menu survives a failed command', async () => {
      fetchMock.mockImplementationOnce(() => Promise.reject(new Error('offline')))
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Too long'

      sendFromCommandMenu('Too long', '/tool_name arg')
      await settle()
      document.querySelector('dialog button').click()
      await settle()
      expect(controller.textareaTarget.value).toBe('/tool_name arg')

      typeWhileCommandIsInFlight('')
      expect(getQuotes(controller).map(q => [q.creativeId, q.feedback])).toEqual([[11, 'Too long']])
      expect(controller.textareaTarget.value).toBe('Too long')
    })

    const typeWhileCommandIsInFlight = (text) => {
      controller.textareaTarget.value = text
      controller.textareaTarget.dispatchEvent(new Event('input', { bubbles: true }))
    }

    test('text typed while a command is in flight becomes the slide feedback', async () => {
      window.localStorage.clear()
      chatDrafts.set('123', 'ordinary draft')
      controller._drafts._activeDraftKey = '123'
      controller.textareaTarget.value = 'ordinary draft'
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = '/compress'

      controller.handleSend(new Event('click'))
      typeWhileCommandIsInFlight('Make the title shorter')
      await settle()

      expect(controller.textareaTarget.value).toBe('Make the title shorter')
      expect(controller._reviewStore.activeQuote.feedback).toBe('Make the title shorter')
      expect(chatDrafts.get('123')).toBe('ordinary draft')
    })

    test('text typed while a command is in flight survives its failure', async () => {
      fetchMock.mockImplementation(() => Promise.reject(new Error('offline')))
      quoteSlide(controller, 11, 'Slide two')
      controller._reviewStore.saveTextarea('Too long')
      controller.textareaTarget.value = '/compress'

      controller.handleSend(new Event('click'))
      typeWhileCommandIsInFlight('Also fix the chart')
      await settle()
      expect(controller._reviewStore.isSuspended).toBe(true) // until the error is dismissed
      document.querySelector('dialog button').click()
      await settle()

      expect(controller.textareaTarget.value).toBe('Too long\nAlso fix the chart')
      expect(controller._reviewStore.activeQuote.feedback).toBe('Too long\nAlso fix the chart')
    })

    const failCommand = async () => {
      fetchMock.mockImplementationOnce(() => Promise.reject(new Error('offline')))
      quoteSlide(controller, 11, 'Slide two')
      controller._reviewStore.saveTextarea('Too long')
      controller.textareaTarget.value = '/compress now'
      controller.handleSend(new Event('click'))
      await settle()
      document.querySelector('dialog button').click()
      await settle()
    }

    test('losing comment permission while editing drops the set-aside slide quote', () => {
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Shorten the title'
      controller.startEditing({ id: 7, content: 'Old message' })

      controller.setCommentPermission(false)
      expect(controller._reviewStore.isSuspended).toBe(false)
      controller.setCommentPermission(true)

      quoteSlide(controller, 12, 'Slide three')
      expect(getQuotes(controller).map(q => [q.creativeId, q.feedback])).toEqual([[12, '']])
    })

    test('sends the displayed inbox alarm and keeps a failed reply for retry', async () => {
      const list = document.createElement('div')
      list.id = 'comments-list'
      list.innerHTML = '<div class="comment-item" data-comment-id="78"><div class="comment-content">Source</div></div>'
      container.appendChild(list)
      controller._isInbox = true
      controller.currentTopicId = controller._systemTopicId = 10
      controller._updateInboxReplyMode()
      expect(controller.quoteIndicatorTextTarget.textContent).toBe('Source')
      controller.textareaTarget.value = 'Answer'
      fetchMock.mockResolvedValueOnce({ ok: false, status: 409, json: async () => ({ errors: ['Failed'] }) })
      controller.handleSend(new Event('click'))
      await settle()

      expect(fetchMock).toHaveBeenCalledTimes(1)
      expect(fetchMock.mock.calls[0][1].body.get('inbox_alarm_id')).toBe('78')
      expect(controller.textareaTarget.value).toBe('Answer')
      document.querySelector('dialog button').click()
      await settle()
      controller.handleSend(new Event('click'))
      await settle()
      expect(fetchMock.mock.calls[1][1].body.get('comment[content]')).toBe('Answer')
      expect(controller.textareaTarget.value).toBe('')
    })

    test('a failed inbox reply keeps its alarm, and picks the latest one only when none is left', async () => {
      const list = document.createElement('div')
      list.id = 'comments-list'
      container.appendChild(list)
      const addAlarm = (id) => list.insertAdjacentHTML('beforeend',
        `<div class="comment-item" id="comment_${id}" data-comment-id="${id}"><div class="comment-content">Alarm ${id}</div></div>`)
      const failSend = async () => {
        fetchMock.mockResolvedValueOnce({ ok: false, status: 409, json: async () => ({ errors: ['Failed'] }) })
        controller.textareaTarget.value = 'Answer'
        controller.handleSend(new Event('click'))
        await settle()
        document.querySelector('dialog button').click()
        await settle()
        return fetchMock.mock.calls.at(-1)[1].body.get('inbox_alarm_id')
      }
      controller._isInbox = true
      controller.currentTopicId = controller._systemTopicId = 10
      controller._updateInboxReplyMode()

      // Nothing was shown, then a notification arrives live: the failure shows it.
      addAlarm(78)
      expect(await failSend()).toBe('')
      expect(controller.quoteIndicatorTextTarget.textContent).toBe('Alarm 78')

      // A newer notification does not replace the one the reply was written for.
      addAlarm(79)
      expect(await failSend()).toBe('78')
      expect(controller.quoteIndicatorTextTarget.textContent).toBe('Alarm 78')

      // Once that notification is gone, the latest one becomes the target.
      document.getElementById('comment_78').remove()
      expect(await failSend()).toBe('78')
      expect(controller.quoteIndicatorTextTarget.textContent).toBe('Alarm 79')
      expect(await failSend()).toBe('79')

      // Outside the System topic a failure leaves the reply target alone.
      controller.currentTopicId = 11
      await failSend()
      expect(controller._inboxAlarmId).toBe('79')
    })

    test('a send after the permission reset does not bring the dropped feedback back', async () => {
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Shorten the title'
      controller.startEditing({ id: 7, content: 'Old message' })
      controller.setCommentPermission(false)
      controller.setCommentPermission(true)

      controller.textareaTarget.value = 'Plain message'
      controller.handleSend(new Event('click'))
      await settle()

      expect(fetchMock.mock.calls[0][1].body.get('comment[content]')).toBe('Plain message')
      expect(getQuotes(controller)).toHaveLength(0)
      expect(controller.textareaTarget.value).toBe('')
    })

    const sendCommandWithFeedback = () => {
      let respond
      fetchMock.mockImplementationOnce(() => new Promise((resolve) => { respond = resolve }))
      quoteSlide(controller, 11, 'Slide two')
      controller._reviewStore.saveTextarea('Too long')
      controller.textareaTarget.value = '/compress'
      controller.handleSend(new Event('click'))
      return () => respond({ ok: true, text: () => Promise.resolve('') })
    }

    test('discarding the draft while a command is in flight drops the set-aside slide quote', async () => {
      const respond = sendCommandWithFeedback()

      controller.discardDraft()
      expect(controller._reviewStore.isSuspended).toBe(false)
      respond()
      await settle()

      expect(getQuotes(controller)).toHaveLength(0)
      expect(controller.textareaTarget.value).toBe('')
    })

    test('switching chats while a command is in flight does not bring the slide quote into the new chat', async () => {
      const respond = sendCommandWithFeedback()

      controller.onChatWillOpen({ creativeId: '456' })
      expect(controller._reviewStore.isSuspended).toBe(false)
      respond()
      await settle()

      expect(getQuotes(controller)).toHaveLength(0)
      expect(controller.textareaTarget.value).not.toContain('Too long')
    })

    test('a command pressed while a review is still sending leaves the sent feedback gone', async () => {
      let respond
      fetchMock.mockImplementationOnce(() => new Promise((resolve) => { respond = resolve }))
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Too long'
      controller.handleSend(new Event('click')) // commits the feedback
      controller.handleSend(new Event('click')) // sends the review
      expect(fetchMock.mock.calls[0][1].body.get('comment[review_type]')).not.toBeNull()

      controller.textareaTarget.value = '/compress'
      controller.handleSend(new Event('click'))
      expect(fetchMock).toHaveBeenCalledTimes(1)
      expect(controller._reviewStore.isSuspended).toBe(false)
      respond({ ok: true, text: () => Promise.resolve('') })
      await settle()

      expect(getQuotes(controller)).toHaveLength(0)
      expect(controller.textareaTarget.value).not.toContain('Too long')
    })

    test('paging while a review is sending quotes the next slide only after it settles', async () => {
      let respond
      fetchMock.mockImplementationOnce(() => new Promise((resolve) => { respond = resolve }))
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Too long'
      controller.handleSend(new Event('click')) // commits the feedback
      controller.handleSend(new Event('click')) // sends the review

      quoteSlide(controller, 12, 'Slide three') // paged while the review is in flight
      expect(getQuotes(controller).map(q => q.creativeId)).toEqual([11])
      respond({ ok: true, text: () => Promise.resolve('') })
      await settle()

      quoteSlide(controller, 12, 'Slide three') // the bridge re-quotes once settled
      expect(getQuotes(controller).map(q => q.creativeId)).toEqual([12])
      expect(getQuotes(controller)[0].text).toBe('Slide three')
    })

    test('paging while a review is sending keeps the sent review intact if it fails', async () => {
      let fail
      fetchMock.mockImplementationOnce(() => new Promise((_, reject) => { fail = reject }))
      quoteSlide(controller, 11, 'Slide two')
      controller.textareaTarget.value = 'Too long'
      controller.handleSend(new Event('click'))
      controller.handleSend(new Event('click'))

      quoteSlide(controller, 12, 'Slide three')
      fail(new Error('offline'))
      await settle()
      document.querySelector('dialog button').click()
      await settle()

      expect(getQuotes(controller).map(q => [q.creativeId, q.feedback])).toEqual([[11, 'Too long']])
      quoteSlide(controller, 12, 'Slide three')
      expect(getQuotes(controller).map(q => q.creativeId)).toEqual([11, 12])
    })

    test('closing the chat drops a failed command kept for a retry', async () => {
      await failCommand()

      controller.onPopupClosed()
      expect(controller._reviewStore.isSuspended).toBe(false)

      quoteSlide(controller, 12, 'Slide three')
      expect(getQuotes(controller).map(q => q.creativeId)).toEqual([12])
    })

    test('a failed typed command stays in the textarea for a retry', async () => {
      await failCommand()

      expect(controller.textareaTarget.value).toBe('/compress now')
      expect(controller._reviewStore.isSuspended).toBe(true)
      quoteSlide(controller, 12, 'Slide three') // paging waits for the command
      expect(getQuotes(controller)).toHaveLength(0)

      controller.handleSend(new Event('click'))
      expect(fetchMock.mock.calls[1][1].body.get('comment[content]')).toBe('/compress now')
      await settle()

      expect(controller._reviewStore.isSuspended).toBe(false)
      expect(controller.textareaTarget.value).toBe('Too long')
    })

    test('clearing a failed command gives the textarea back to the slide quote', async () => {
      await failCommand()

      typeWhileCommandIsInFlight('/compress')
      expect(controller._reviewStore.isSuspended).toBe(true)
      typeWhileCommandIsInFlight('  ')

      expect(controller._reviewStore.isSuspended).toBe(false)
      expect(controller.textareaTarget.value).toBe('Too long')
    })

    test('feedback written over a failed command goes to the slide quote', async () => {
      await failCommand()

      controller.textareaTarget.value = 'Also fix the chart'
      controller.handleSend(new Event('click'))

      expect(fetchMock).toHaveBeenCalledTimes(1)
      expect(controller._reviewStore.isSuspended).toBe(false)
      expect(getQuotes(controller)[0].feedback).toBe('Too long\nAlso fix the chart')
    })

    test('a sent Ask question settles so the slide on screen is quoted again', async () => {
      const settled = jest.fn()
      controller.element.addEventListener('comments--form:submit-settled', settled)
      quoteSlideSelection(controller, 11, 'Tiny', { kind: 'question' })
      controller.textareaTarget.value = 'Why tiny?'

      controller.handleSend(new Event('click'))
      expect(fetchMock.mock.calls[0][1].body.get('comment[review_type]')).toBe('question')
      expect(settled).not.toHaveBeenCalled()
      await settle()

      expect(settled).toHaveBeenCalledTimes(1)
      expect(settled.mock.calls[0][0].detail).toEqual({ submissionId: null })
    })
  })

  describe('sending a question quote', () => {
    test.each([false, true])('carries run options and topic through question submission (retry=%s)', async (retry) => {
      const fetchMock = jest.fn(() => Promise.resolve({ ok: true, text: () => Promise.resolve('') }))
      if (retry) {
        fetchMock.mockResolvedValueOnce({ ok: false, status: 422 })
          .mockResolvedValueOnce({ headers: new Headers({ 'X-CSRF-Token': 'question-fresh' }) })
      }
      const originalFetch = global.fetch
      global.fetch = fetchMock
      const meta = document.createElement('meta')
      meta.name = 'csrf-token'
      meta.content = 'token'
      document.head.appendChild(meta)
      try {
        controller.creativeId = '123'
        controller._mainTopicId = '55'
        container.querySelector('select').value = 'max'

        controller.appendReviewQuote(42, 'Why?')
        const quote = controller._reviewStore.activeQuote
        controller._sendQuestionQuote({ ...quote, type: 'question', feedback: 'Explain' })

        expect(fetchMock).toHaveBeenCalledTimes(1)
        const [url, options] = fetchMock.mock.calls[0]
        expect(url).toBe('/creatives/123/comments')
        const body = options.body
        expect(body.get('comment[review_type]')).toBe('question')
        expect(body.get('comment[quoted_comment_id]')).toBe('42')
        expect(body.get('comment[topic_id]')).toBe('55')
        expect(body.get('comment[agent_run_options][reasoning_effort]')).toBe('max')
        expect(body.get('comment[agent_run_options][model]')).toBeNull()
        expect(body.get('comment[quoted_text]')).toBeNull()
        const nextMessage = new FormData(controller.formTarget)
        expect(nextMessage.get('comment[quoted_comment_id]')).toBe('')
        expect(nextMessage.get('comment[quoted_text]')).toBe('')
        await new Promise((resolve) => setTimeout(resolve, 0))
        expect(fetchMock).toHaveBeenCalledTimes(retry ? 3 : 1)
        if (retry) {
          expect(fetchMock.mock.calls[2][1].body).toBe(body)
          expect(fetchMock.mock.calls[2][1].headers.get('X-CSRF-Token')).toBe('question-fresh')
        }
        expect(controller._hasRetried).toBe(false)
        expect(controller.sending).toBe(false)
      } finally {
        global.fetch = originalFetch
        meta.remove()
      }
    })

    describe('that fails', () => {
      const originalFetch = global.fetch
      let fail
      let meta

      beforeEach(() => {
        meta = document.createElement('meta')
        meta.name = 'csrf-token'
        meta.content = 'token'
        document.head.appendChild(meta)
        global.fetch = jest.fn(() => new Promise((_resolve, reject) => { fail = () => reject(new Error('offline')) }))
        jest.spyOn(controller, 'clearImageAttachments').mockImplementation(() => {})
        controller.creativeId = '123'
        controller.appendReviewQuote(42, 'Why?', { type: 'question' })
        controller.textareaTarget.value = 'Explain'
        controller.handleSend({ preventDefault: jest.fn() })
        expect(fetch).toHaveBeenCalledTimes(1)
        expect(getQuotes(controller)).toHaveLength(0)
      })

      afterEach(() => {
        global.fetch = originalFetch
        meta.remove()
        document.querySelectorAll('.modal-dialog-overlay, dialog').forEach(el => el.remove())
      })

      const settle = async () => { for (let i = 0; i < 3; i++) await new Promise(resolve => setTimeout(resolve, 0)) }

      test('returns the quote and its text, ready to send again', async () => {
        fail()
        await settle()
        expect(getQuotes(controller).map(q => [q.commentId, q.type, q.feedback])).toEqual([[42, 'question', 'Explain']])
        expect(controller.textareaTarget.value).toBe('Explain')
        expect(controller.quotedCommentIdTarget.value).toBe('42')
        expect(controller.submitTarget.dataset.submitMode).toBe('send-question')
        expect(container.querySelectorAll('.review-quote-chip')).toHaveLength(1)
      })

      test('leaves a quote written meanwhile active and only adds the chip', async () => {
        controller.appendReviewQuote(43, 'Other')
        controller.textareaTarget.value = 'Newer feedback'
        fail()
        await settle()
        expect(controller.textareaTarget.value).toBe('Newer feedback')
        expect(getQuotes(controller).map(q => [q.commentId, q.feedback])).toEqual([[43, 'Newer feedback'], [42, 'Explain']])
      })

      test('waits for the end of a message edit begun meanwhile', async () => {
        controller.startEditing({ id: 7, content: 'Old message' })
        fail()
        await settle()
        expect(controller.textareaTarget.value).toBe('Old message')
        expect(controller.submitTarget.dataset.submitMode).toBe('edit')
        expect(getQuotes(controller)).toHaveLength(0)

        controller.handleCancel({ preventDefault: jest.fn() })
        expect(getQuotes(controller).map(q => q.commentId)).toEqual([42])
        expect(controller.textareaTarget.value).toBe('Explain')
      })

      test('stays out of another chat', async () => {
        controller.creativeId = '124'
        fail()
        await settle()
        expect(getQuotes(controller)).toHaveLength(0)
      })
    })
  })
})
