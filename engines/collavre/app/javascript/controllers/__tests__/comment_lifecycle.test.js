/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const csrfFetch = jest.fn()
jest.unstable_mockModule('../../lib/api/csrf_fetch', () => ({ default: csrfFetch }))
const { default: CommentController } = await import('../comment_controller')
const { cancelAgentTask } = await import('../comments/presence_tasks')
const { isStreaming } = await import('../comments/comment_streams')

function mount(text, streaming, id = '42') {
  const element = document.createElement('div')
  Object.assign(element.dataset, { aiUser: 'true', commentId: id })
  if (streaming !== undefined) element.dataset.streaming = String(streaming)
  element.innerHTML = '<div class="comment-content"></div>'
  const content = element.firstElementChild
  content.textContent = text
  document.body.replaceChildren(element)
  const controller = Object.create(CommentController.prototype)
  Object.defineProperty(controller, 'element', { value: element })
  controller.connect()
  return { controller, content }
}

beforeEach(() => {
  jest.useFakeTimers()
  csrfFetch.mockReset()
})

afterEach(() => {
  jest.advanceTimersByTime(11000)
  jest.useRealTimers()
  document.body.replaceChildren()
})

test('Turbo replacements inherit an active stream until the server ends it', () => {
  const queued = mount('...', false)
  expect(queued.content.querySelector('.streaming-dots')).toBeTruthy()
  queued.controller.disconnect()
  const chunk = mount('first')
  expect(chunk.content.querySelector('.streaming-cursor')).toBeTruthy()
  chunk.controller.disconnect()
  const final = mount('done', false)
  expect(final.content.textContent).toBe('done')
  expect(isStreaming('42')).toBe(false)
  final.controller.disconnect()
})

test('a replacement owns the idle timeout and reconnects with a single cursor', () => {
  const first = mount('first', true)
  jest.advanceTimersByTime(9000)
  first.controller.disconnect()
  const next = mount('second')
  next.controller.disconnect()
  next.controller.connect()
  jest.advanceTimersByTime(1000)
  expect(next.content.querySelectorAll('.streaming-cursor')).toHaveLength(1)
  jest.advanceTimersByTime(9000)
  expect(next.content.textContent).toBe('second')
  expect(next.content.classList.contains('streaming')).toBe(false)
  expect(isStreaming('42')).toBe(false)
  next.controller.disconnect()
})

test('leaving a topic releases its DOM and expires the cached cursor before return', () => {
  const first = mount('first', true)
  first.controller.disconnect()
  const other = mount('other', undefined, '43')
  expect(other.content.textContent).toBe('other')
  other.controller.disconnect()
  jest.advanceTimersByTime(10000)
  expect(isStreaming('42')).toBe(false)
  expect(first.content.querySelector('.streaming-cursor')).toBeTruthy()
  document.body.replaceChildren(first.controller.element)
  first.controller.connect()
  expect(first.content.textContent).toBe('first')
  first.controller.disconnect()
})

test('a failed stop can be retried after the click event has been released', async () => {
  const button = document.createElement('button')
  const controller = Object.create(CommentController.prototype)
  let result
  button.onclick = event => { result = controller.cancelTask(event) }
  button.click()
  expect(csrfFetch).not.toHaveBeenCalled()
  button.dataset.taskId = '55'
  csrfFetch.mockRejectedValueOnce(new Error('offline')).mockResolvedValueOnce({ ok: false })
  for (let i = 0; i < 2; i++) {
    button.click()
    expect(button.disabled).toBe(true)
    await result
    expect(button.disabled).toBe(false)
  }
  expect(csrfFetch).toHaveBeenCalledTimes(2)
})

test('the comment and presence controls share one in-flight cancellation', async () => {
  const owner = {
    dropAgentTask: jest.fn(), maybeStopAgentTaskPoll: jest.fn(),
    syncGlobalAgentTasks: jest.fn(), renderTypingIndicator: jest.fn()
  }
  csrfFetch.mockResolvedValue({ ok: true })
  const button = document.createElement('button')
  button.dataset.taskId = '55'
  const event = { currentTarget: button, preventDefault() {}, stopPropagation() {} }
  const controller = Object.create(CommentController.prototype)
  await Promise.all([controller.cancelTask(event), controller.cancelTask(event), cancelAgentTask(owner, 55, 9)])
  expect(csrfFetch).toHaveBeenCalledTimes(1)
  expect(csrfFetch).toHaveBeenCalledWith('/tasks/55/cancel', expect.objectContaining({ method: 'POST' }))
  expect(owner.dropAgentTask).toHaveBeenCalledWith(9, 55)
  expect(button.disabled).toBe(true)
})
