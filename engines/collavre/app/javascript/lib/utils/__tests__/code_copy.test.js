import { jest } from '@jest/globals'
import CommentController from '../../../controllers/comment_controller'
import { addCodeCopyButtons } from '../code_copy'

beforeEach(() => {
  jest.useFakeTimers()
  document.body.innerHTML = `
    <template id="code-copy-template">
      <button class="code-copy-button" aria-label="Copy code"
        data-copied-label="Copied" data-failed-label="Failed"></button>
    </template>
    <code>inline</code>
    <pre><code><span>if (a &lt; b)</span>\n  go()\n<span class="streaming-cursor">▍</span></code></pre>`
  document.execCommand = jest.fn(() => true)
})

afterEach(() => {
  delete document.execCommand
  document.body.replaceChildren()
  jest.useRealTimers()
})

test('copies only block source, preserving whitespace and leaving the row untouched', async () => {
  const parentClick = jest.fn()
  const pre = document.querySelector('pre')
  pre.addEventListener('click', parentClick)
  addCodeCopyButtons(document.body)
  addCodeCopyButtons(document.body)
  expect(document.querySelectorAll('button')).toHaveLength(1)
  let copied
  document.execCommand.mockImplementation(() => {
    copied = document.activeElement.value
    return true
  })
  const button = pre.querySelector('button')
  button.click()
  await Promise.resolve()
  expect(parentClick).not.toHaveBeenCalled()
  expect(document.execCommand).toHaveBeenCalledWith('copy')
  expect(copied).toBe('if (a < b)\n  go()\n')
  expect(pre.querySelector('.streaming-cursor')).toBeTruthy()
  expect(button.title).toBe('Copied')
  expect(button.dataset.state).toBe('copied')
  jest.advanceTimersByTime(2000)
  expect(button.dataset.state).toBeUndefined()
  expect(button.getAttribute('aria-label')).toBe('Copy code')
})

test('shows a temporary failure state when copying is unavailable', async () => {
  document.execCommand.mockReturnValue(false)
  addCodeCopyButtons(document.body)
  const button = document.querySelector('button')
  button.click()
  await Promise.resolve()
  expect(button.dataset.state).toBe('failed')
  expect(button.getAttribute('aria-label')).toBe('Failed')
  jest.advanceTimersByTime(2000)
  expect(button.title).toBe('Copy code')
})

test('skips editable code and pages without a template', () => {
  const code = document.querySelector('pre code')
  Object.defineProperty(code, 'isContentEditable', { value: true })
  addCodeCopyButtons(document.body)
  document.querySelector('template').remove()
  addCodeCopyButtons(document.body)
  expect(document.querySelector('button')).toBeNull()
})

test('restores copy behavior once and clears transient feedback after Turbo clones a block', async () => {
  addCodeCopyButtons(document.body)
  const pre = document.querySelector('pre')
  pre.querySelector('button').click()
  await Promise.resolve()
  const restored = pre.cloneNode(true)
  pre.replaceWith(restored)
  document.execCommand.mockClear()

  addCodeCopyButtons(document.body)
  addCodeCopyButtons(document.body)
  expect(restored.querySelectorAll('button')).toHaveLength(1)
  const button = restored.querySelector('button')
  expect(button.dataset.state).toBeUndefined()
  expect(button.getAttribute('aria-label')).toBe('Copy code')
  button.click()
  await Promise.resolve()
  expect(document.execCommand).toHaveBeenCalledTimes(1)
  expect(button.dataset.state).toBe('copied')
})

test('renders copyable code in both the comment body and action on connect', () => {
  const element = document.createElement('div')
  element.innerHTML = '<div class="comment-content">```\nbody\n```</div><div class="comment-action-markdown">```\naction\n```</div>'
  document.body.append(element)
  const controller = Object.create(CommentController.prototype)
  Object.defineProperty(controller, 'element', { value: element })
  const frame = globalThis.requestAnimationFrame
  globalThis.requestAnimationFrame = callback => callback()
  try {
    controller.connect()
    expect(element.querySelectorAll('pre > .code-copy-button')).toHaveLength(2)
    expect(Array.from(element.querySelectorAll('pre > code'), code => code.textContent.trim())).toEqual(['body', 'action'])
  } finally {
    globalThis.requestAnimationFrame = frame
    controller._unwatchSelection?.()
  }
})
