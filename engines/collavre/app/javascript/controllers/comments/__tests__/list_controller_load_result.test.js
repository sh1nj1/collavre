/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { resumeResync } from '../popup_resume_resync'
import CommentsListController from '../list_controller'

// loadInitialComments reports its outcome so callers (the popup's resume
// resync) can tell a failed reload from an in-flight or successful one.
const buildController = (fetchComments) => {
  const controller = Object.create(CommentsListController.prototype)
  controller.creativeId = '42'
  controller.currentTopicId = ''
  controller.selection = new Set()
  controller._loadCommentsVersion = 0
  controller.prevMsgNavigator = { reset: jest.fn() }
  Object.defineProperties(controller, {
    element: { value: document.createElement('div') },
    listTarget: { value: document.createElement('div') },
    popupController: { value: null },
    formController: { value: null, configurable: true },
  })
  controller.fetchComments = fetchComments
  controller.scrollToBottom = jest.fn()
  controller.reportRenderedAllTopics = jest.fn()
  controller.markCommentsRead = jest.fn()
  return controller
}

describe('CommentsListController#loadInitialComments result', () => {
  test('resolves true after rendering the list', async () => {
    const controller = buildController(jest.fn().mockResolvedValue('<div class="comment-item"></div>'))

    await expect(controller.loadInitialComments()).resolves.toBe(true)
    expect(controller.initialLoadComplete).toBe(true)
  })

  test('resolves false after rendering a load error', async () => {
    const message = 'Could not load "Today < Tomorrow & Saturday"'
    const controller = buildController(jest.fn().mockRejectedValue(new Error(message)))

    await expect(controller.loadInitialComments()).resolves.toBe(false)
    expect(controller.listTarget.querySelector('.comments-list-error').textContent).toBe(message)
  })

  test('resolves undefined when a newer reload superseded a failed one', async () => {
    let rejectFirst
    const fetchComments = jest.fn()
      .mockImplementationOnce(() => new Promise((_resolve, reject) => { rejectFirst = reject }))
      .mockImplementationOnce(() => new Promise(() => {}))
    const controller = buildController(fetchComments)

    const first = controller.loadInitialComments()
    controller.loadInitialComments()
    rejectFirst(new Error('stale'))

    await expect(first).resolves.toBeUndefined()
    expect(controller.listTarget.querySelector('.comments-list-error')).toBeNull()
  })
})

describe('chat load recovery', () => {
  let controller
  let fetchComments
  const failed = new TypeError('Failed to fetch')
  const button = () => controller.listTarget.querySelector('button')

  beforeEach(() => {
    jest.useFakeTimers()
    fetchComments = jest.fn().mockRejectedValue(failed)
    controller = buildController(fetchComments)
    controller.element.dataset.loadFailed = 'Could not load messages.'
    controller.element.dataset.retryLoad = 'Try again'
    controller.listTarget.innerHTML = '<div class="comments-loading"></div>'
  })

  afterEach(() => {
    jest.useRealTimers()
    jest.restoreAllMocks()
  })

  test('retries after 1s and 3s, then waits for a manual retry', async () => {
    await controller.loadInitialComments()
    expect(controller.listTarget.querySelector('.comments-loading')).toBeNull()
    expect(controller.listTarget.textContent).toBe('Could not load messages.Try again')
    await jest.advanceTimersByTimeAsync(999)
    expect(fetchComments).toHaveBeenCalledTimes(1)
    await jest.advanceTimersByTimeAsync(3000)
    expect(fetchComments).toHaveBeenCalledTimes(2)
    await jest.advanceTimersByTimeAsync(10000)
    expect(fetchComments).toHaveBeenCalledTimes(3)
    expect(controller.listTarget.querySelectorAll('button')).toHaveLength(1)
    fetchComments.mockResolvedValue('Recovered')
    button().click()
    button().click()
    await jest.advanceTimersByTimeAsync(5000)
    expect(fetchComments).toHaveBeenCalledTimes(4)
    expect(controller.listTarget.textContent).toBe('Recovered')
  })

  // jsdom has no layout: place each message by its text so anchors can be measured.
  const layOut = (tops) => {
    jest.spyOn(HTMLElement.prototype, 'getBoundingClientRect').mockImplementation(function () {
      const top = this === controller.listTarget ? 0 : tops[this.textContent] - controller.listTarget.scrollTop
      return { top, bottom: top + 50 }
    })
  }
  const item = (id, text) => `<div class="comment-item" data-comment-id="${id}">${text}</div>`

  const retryWithReadingPosition = async (html) => {
    const list = controller.listTarget
    list.innerHTML = item(1, 'One') + item(2, 'Two') + item(3, 'Three')
    list.scrollTop = 120
    Object.defineProperty(list, 'scrollHeight', { value: 500 })
    layOut({ One: 0, Two: 100, Three: 200, Zero: 0, 'Two again': 300, Latest: 900 })
    const form = { textareaTarget: { value: 'Draft' }, resendSource: { content: 'Draft' },
      shouldAutoFocusOnOpen: () => false }
    Object.defineProperty(controller, 'formController', { value: form })
    await controller.loadInitialComments()
    expect(list.querySelectorAll('.comment-item')).toHaveLength(3)
    fetchComments.mockResolvedValue(html)
    button().click()
    await jest.advanceTimersByTimeAsync(5000)
    expect(fetchComments).toHaveBeenCalledTimes(2)
    return { list, form }
  }

  test('manual recovery cancels the timer and keeps the draft and visible message', async () => {
    // Message 2 was 20px above the viewport; it moves from 100 to 300 in the new page.
    const { list, form } = await retryWithReadingPosition(item(0, 'Zero') + item(2, 'Two again'))
    expect(list.textContent).toBe('ZeroTwo again')
    expect(list.scrollTop).toBe(320)
    expect(controller.stickToBottom).toBe(false)
    expect(controller.allNewerLoaded).toBe(true)
    expect(controller.scrollToBottom).not.toHaveBeenCalled()
    expect(form.textareaTarget.value).toBe('Draft')
  })

  test('recovery uses the next message when the visible one is gone', async () => {
    const { list } = await retryWithReadingPosition(item(0, 'Zero') + item(9, 'Latest'))
    expect(fetchComments.mock.calls[1][0]).toEqual({ position_comment_id: '2' })
    expect(list.scrollTop).toBe(920)
    expect(controller.scrollToBottom).not.toHaveBeenCalled()
  })

  test('recovery falls back to the latest messages when nothing follows the visible one', async () => {
    const { list } = await retryWithReadingPosition(item(0, 'Zero'))
    expect(list.textContent).toBe('Zero')
    expect(controller.scrollToBottom).toHaveBeenCalled()
  })

  describe('refresh that keeps the reading position', () => {
    let list

    beforeEach(() => {
      list = controller.listTarget
      list.innerHTML = item(1, 'One') + item(2, 'Two') + item(3, 'Three')
      list.scrollTop = 120
      Object.defineProperty(list, 'scrollHeight', { value: 500, configurable: true })
      layOut({ One: 0, Two: 100, Three: 200, Four: 400 })
      fetchComments.mockResolvedValue(item(2, 'Two') + item(3, 'Three') + item(4, 'Four'))
    })

    test('requests the messages around the reader and reports newer ones', async () => {
      controller.loadedPageHasNewer = true
      await controller.loadInitialComments({ keepPosition: true })
      expect(fetchComments.mock.calls[0][0]).toEqual({ position_comment_id: '2' })
      expect(list.scrollTop).toBe(120)
      expect(controller.allNewerLoaded).toBe(false)
      expect(controller.scrollToBottom).not.toHaveBeenCalled()
    })

    test('follows scrolling done while the request was in flight', async () => {
      const load = controller.loadInitialComments({ keepPosition: true })
      list.scrollTop = 210
      await load
      expect(list.scrollTop).toBe(210)
    })

    describe('when the reader leaves the requested page in flight', () => {
      const tops = { One: 0, Two: 100, Three: 200, Four: 400, Five: 500, Six: 600 }

      beforeEach(() => {
        list.innerHTML = item(1, 'One') + item(2, 'Two') + item(3, 'Three') + item(4, 'Four') + item(5, 'Five')
        Object.defineProperty(list, 'scrollHeight', { value: 1000, configurable: true })
        layOut(tops)
        controller.loadedPageHasNewer = true
      })

      test.each([
        ['below', 510, '5', item(1, 'One') + item(2, 'Two') + item(3, 'Three'), item(4, 'Four') + item(5, 'Five') + item(6, 'Six')],
        ['above', 10, '1', item(2, 'Two') + item(3, 'Three') + item(4, 'Four'), item(1, 'One') + item(2, 'Two')],
      ])('reloads around a reader now %s it', async (_side, scrollTop, id, stalePage, page) => {
        fetchComments.mockResolvedValueOnce(stalePage).mockResolvedValueOnce(page)
        const load = controller.loadInitialComments({ keepPosition: true })
        list.scrollTop = scrollTop
        await expect(load).resolves.toBe(true)
        expect(fetchComments.mock.calls.map(([params]) => params))
          .toEqual([{ position_comment_id: '2' }, { position_comment_id: id }])
        expect(list.scrollTop).toBe(scrollTop)
        expect(controller.allNewerLoaded).toBe(false)
        expect(controller.initialLoadComplete).toBe(true)
        expect(controller.scrollToBottom).not.toHaveBeenCalled()
      })

      test('still completes when a message was selected in flight', async () => {
        fetchComments.mockResolvedValueOnce(item(2, 'Two')).mockResolvedValueOnce(item(5, 'Five'))
        const load = controller.loadInitialComments({ keepPosition: true })
        list.scrollTop = 510
        controller.selection.add('5')
        await load
        expect(fetchComments).toHaveBeenCalledTimes(2)
        expect(controller.initialLoadComplete).toBe(true)
      })

      test('does not reload when nothing newer than the page exists', async () => {
        controller.loadedPageHasNewer = false
        fetchComments.mockResolvedValue(item(2, 'Two') + item(3, 'Three'))
        const load = controller.loadInitialComments({ keepPosition: true })
        list.scrollTop = 510
        await load
        expect(fetchComments).toHaveBeenCalledTimes(1)
        expect(controller.scrollToBottom).toHaveBeenCalled()
        expect(controller.allNewerLoaded).toBe(true)
      })

      test('does not reload when every message is gone', async () => {
        fetchComments.mockResolvedValue('')
        const load = controller.loadInitialComments({ keepPosition: true })
        list.scrollTop = 510
        await load
        expect(fetchComments).toHaveBeenCalledTimes(1)
      })
    })

    test.each([[true, ''], [false, 'Two']])('with newer messages outside the page (%s) offers to resend "%s"', async (hasNewer, draft) => {
      const resent = `<div class="comment-item" data-comment-id="2" data-topic-id="9" data-user-id="1" data-resend-count="2">Two<button class="edit-comment-btn" data-comment-content="Two"></button></div>`
      const form = {
        canComment: true, element: document.createElement('form'), textareaTarget: document.createElement('textarea'),
        submitTarget: document.createElement('button'), privateCheckboxTarget: { checked: false },
        _reviewStore: { isEmpty: true }, currentImageFiles: () => [], _autoResize: jest.fn(),
        shouldAutoFocusOnOpen: () => false,
      }
      Object.defineProperty(controller, 'formController', { value: form })
      document.body.dataset.currentUserId = '1'
      controller.currentTopicId = '9'
      controller.loadedPageHasNewer = hasNewer
      fetchComments.mockResolvedValue(resent)
      await controller.loadInitialComments({ keepPosition: true })
      delete document.body.dataset.currentUserId
      expect(controller.scrollToBottom).not.toHaveBeenCalled()
      expect(form.textareaTarget.value).toBe(draft)
    })

    test('uses the requested position when the list was emptied in flight', async () => {
      const load = controller.loadInitialComments({ keepPosition: true })
      list.replaceChildren()
      await load
      expect(list.scrollTop).toBe(120)
    })

    test('follows the latest message when the reader is at the end', async () => {
      Object.defineProperty(list, 'scrollHeight', { value: 150, configurable: true })
      await controller.loadInitialComments({ keepPosition: true })
      expect(fetchComments.mock.calls[0][0]).toEqual({})
      expect(controller.scrollToBottom).toHaveBeenCalled()
    })

    test('keeps the position at the end of a page that newer messages follow', async () => {
      Object.defineProperty(list, 'scrollHeight', { value: 150, configurable: true })
      controller.allNewerLoaded = false
      await controller.loadInitialComments({ keepPosition: true })
      expect(fetchComments.mock.calls[0][0]).toEqual({ position_comment_id: '2' })
    })

    test('never anchors to the source message of a sub-topic', async () => {
      list.firstElementChild.classList.add('sub-topic-reference')
      list.scrollTop = 0
      await controller.loadInitialComments({ keepPosition: true })
      expect(fetchComments.mock.calls[0][0]).toEqual({ position_comment_id: '2' })
    })

    test('other reloads still show the latest messages', async () => {
      await controller.loadInitialComments()
      expect(fetchComments.mock.calls[0][0]).toEqual({})
      expect(controller.scrollToBottom).toHaveBeenCalled()
    })
  })

  test('recovery without identifiable messages uses the latest messages', async () => {
    const list = controller.listTarget
    list.innerHTML = '<div class="comment-item">Old</div>'
    Object.defineProperty(list, 'scrollHeight', { value: 500 })
    await controller.loadInitialComments()
    fetchComments.mockResolvedValue('Updated')
    button().click()
    await jest.advanceTimersByTimeAsync(5000)
    expect(list.textContent).toBe('Updated')
    expect(controller.scrollToBottom).toHaveBeenCalled()
  })

  test('offline waits for online resync and preserves the original first-page request', async () => {
    jest.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
    controller.showFirstMessage = jest.fn()
    await controller.loadInitialComments({ firstPage: true })
    await jest.advanceTimersByTimeAsync(5000)
    expect(fetchComments).toHaveBeenCalledTimes(1)
    fetchComments.mockResolvedValue('First')
    controller.element.style.display = 'flex'
    resumeResync({ element: controller.element, listController: controller }, { force: true })
    await jest.advanceTimersByTimeAsync(0)
    expect(fetchComments.mock.calls[1][0]).toEqual({ after_id: 0 })
    expect(controller.showFirstMessage).toHaveBeenCalled()
  })

  test.each([403, 503])('HTTP %i only retries server failures', async status => {
    controller.listTarget.innerHTML = '<div class="comment-item">Previous</div>'
    fetchComments.mockRejectedValue(Object.assign(new Error('Denied'), { status }))
    await controller.loadInitialComments()
    await jest.advanceTimersByTimeAsync(1000)
    expect(controller.listTarget.textContent.includes('Previous')).toBe(status === 503)
    expect(fetchComments).toHaveBeenCalledTimes(status === 503 ? 2 : 1)
  })

  test('stale timers and buttons cannot reload a different topic', async () => {
    await controller.loadInitialComments()
    const stale = button()
    controller.currentTopicId = 'another'
    await jest.advanceTimersByTimeAsync(1000)
    stale.click()
    expect(fetchComments).toHaveBeenCalledTimes(1)
    fetchComments.mockResolvedValue('Another')
    await controller.loadInitialComments()
    stale.click()
    expect(fetchComments).toHaveBeenCalledTimes(2)
    expect(controller.listTarget.textContent).toBe('Another')
  })
})
