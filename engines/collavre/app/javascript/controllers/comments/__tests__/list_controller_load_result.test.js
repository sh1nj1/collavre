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

  test('recovery falls back to the latest messages when the visible one is gone', async () => {
    const { list } = await retryWithReadingPosition(item(9, 'Latest'))
    expect(list.textContent).toBe('Latest')
    expect(controller.scrollToBottom).toHaveBeenCalled()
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
