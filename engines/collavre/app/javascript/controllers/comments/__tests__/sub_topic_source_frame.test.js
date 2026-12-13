/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import SubTopicSourceFrame, {
  COLLAPSED_CLASS, MAX_SHARE, MIN_SHARE, RESIZING_CLASS, STORAGE_KEY, WIDE_CLASS, clampShare, previewOf,
} from '../sub_topic_source_frame'

function build({ wide = false } = {}) {
  document.body.innerHTML = `
    <div class="comments-split${wide ? ` ${WIDE_CLASS}` : ''}">
      <section class="sub-topic-source">
        <header class="sub-topic-source-header">
          <button type="button" class="sub-topic-source-toggle" data-collapse-label="Collapse" data-expand-label="Expand"></button>
          <span class="sub-topic-source-meta"></span>
          <span class="sub-topic-source-preview"></span>
          <span class="sub-topic-source-link"></span>
        </header>
        <div class="sub-topic-source-body"></div>
      </section>
      <div class="sub-topic-source-resizer"></div>
      <div id="comments-list"></div>
    </div>`
  const split = document.querySelector('.comments-split')
  const section = document.querySelector('.sub-topic-source')
  split.getBoundingClientRect = () => ({ top: 100, left: 200, height: 500, width: 1000 })
  section.getBoundingClientRect = () => ({ height: 200, width: 450 })
  return {
    split,
    section,
    toggle: section.querySelector('.sub-topic-source-toggle'),
    resizer: split.querySelector('.sub-topic-source-resizer'),
  }
}

function message(html) {
  const template = document.createElement('template')
  template.innerHTML = html
  return template.content.firstElementChild
}

const stored = () => JSON.parse(localStorage.getItem(STORAGE_KEY))
const pointer = (type, init = {}) => {
  const event = new Event(type, { bubbles: true, cancelable: true })
  return Object.assign(event, { pointerId: 1, button: 0, ...init })
}
const key = (name, init = {}) => new KeyboardEvent('keydown', { key: name, bubbles: true, cancelable: true, ...init })

let frame
const start = (parts, options = {}) => {
  frame = new SubTopicSourceFrame({ split: parts.split, frame: parts.section, ...options })
  return frame
}

afterEach(() => {
  frame?.destroy()
  frame = null
  localStorage.clear()
  document.body.innerHTML = ''
  jest.restoreAllMocks()
})

describe('the header', () => {
  test('shows who wrote the message, when, and the link to its topic', () => {
    const parts = build()
    start(parts)

    frame.render(message(`
      <div class="comment-item sub-topic-reference">
        <div class="comment-byline"><strong>Ada</strong><span>· <time datetime="2026-01-01">1 day ago</time></span></div>
        <div class="comment-content">The   whole
          message.</div>
        <div class="sub-topic-reference-source"><a class="comment-topic-switch" data-short-label="Open in #Plan" data-topic-id="3">Original message · open in #Plan</a></div>
      </div>`))

    expect(parts.section.querySelector('.sub-topic-source-meta').textContent).toBe('Ada · 1 day ago')
    const link = parts.section.querySelector('.sub-topic-source-link a')
    expect(link.textContent).toBe('Open in #Plan')
    expect(link.dataset.topicId).toBe('3')
    // Without a passage the preview is how the message starts.
    expect(parts.section.querySelector('.sub-topic-source-preview').textContent).toBe('The whole message.')
  })

  test('makes do with what the message has', () => {
    const parts = build()
    start(parts)

    // No time, a link without a short label.
    frame.render(message(`
      <div class="comment-item sub-topic-reference" data-sub-topic-quote="the  passage">
        <div class="comment-byline"><strong>Ada</strong></div>
        <div class="comment-content">Before the passage after.</div>
        <div class="sub-topic-reference-source"><a class="comment-topic-switch">in #Plan</a></div>
      </div>`))
    expect(parts.section.querySelector('.sub-topic-source-meta').textContent).toBe('Ada')
    expect(parts.section.querySelector('.sub-topic-source-link').textContent).toBe('in #Plan')
    expect(parts.section.querySelector('.sub-topic-source-preview').textContent).toBe('the passage')

    // No name, no link.
    frame.render(message('<div class="comment-item"><div class="comment-byline"></div><div class="comment-content">x</div></div>'))
    expect(parts.section.querySelector('.sub-topic-source-meta').childNodes.length).toBe(0)
    expect(parts.section.querySelector('.sub-topic-source-link').childNodes.length).toBe(0)

    // No message.
    frame.render(null)
    expect(parts.section.querySelector('.sub-topic-source-preview').textContent).toBe('')
  })

  test('keeps the preview to one short line', () => {
    const long = message(`<div data-sub-topic-quote="${'word '.repeat(100)}"></div>`)
    expect(previewOf(long).length).toBe(200)
    expect(previewOf(undefined)).toBe('')
  })
})

describe('folding', () => {
  test('folds and unfolds, remembering the choice and the place in the message', () => {
    const parts = build()
    const onExpand = jest.fn()
    start(parts, { onExpand })
    expect(parts.section.classList.contains(COLLAPSED_CLASS)).toBe(false)
    expect(parts.toggle.getAttribute('aria-expanded')).toBe('true')
    expect(parts.toggle.title).toBe('Collapse')
    frame.body.scrollTop = 80
    const outer = jest.fn()
    parts.section.addEventListener('click', outer)

    parts.toggle.click()
    expect(parts.section.classList.contains(COLLAPSED_CLASS)).toBe(true)
    expect(parts.toggle.getAttribute('aria-expanded')).toBe('false')
    expect(parts.toggle.getAttribute('aria-label')).toBe('Expand')
    expect(stored().collapsed).toBe(true)
    expect(onExpand).not.toHaveBeenCalled()
    // The chat's click handling on the pane never hears of it.
    expect(outer).not.toHaveBeenCalled()

    frame.body.scrollTop = 0
    parts.toggle.click()
    expect(parts.section.classList.contains(COLLAPSED_CLASS)).toBe(false)
    expect(frame.body.scrollTop).toBe(80)
    expect(stored().collapsed).toBe(false)
    expect(onExpand).toHaveBeenCalledTimes(1)
  })

  test('starts folded when that was the last choice, and unfolds without a listener', () => {
    localStorage.setItem(STORAGE_KEY, JSON.stringify({ collapsed: true }))
    const parts = build()
    parts.toggle.removeAttribute('data-expand-label')
    start(parts)

    expect(frame.collapsed).toBe(true)
    expect(parts.section.classList.contains(COLLAPSED_CLASS)).toBe(true)
    expect(parts.toggle.title).toBe('')

    parts.toggle.click()
    expect(frame.collapsed).toBe(false)
  })
})

describe('the divider', () => {
  test('sets the height of the pane above the messages by dragging', () => {
    const parts = build()
    start(parts)
    expect(parts.resizer.getAttribute('aria-orientation')).toBe('horizontal')
    expect(parts.resizer.getAttribute('aria-valuemin')).toBe('15')
    expect(parts.resizer.getAttribute('aria-valuemax')).toBe('80')
    // Nothing chosen yet: what the stylesheet gives (200 of 500).
    expect(parts.resizer.getAttribute('aria-valuenow')).toBe('40')
    parts.resizer.setPointerCapture = jest.fn()
    parts.resizer.releasePointerCapture = jest.fn()

    const down = pointer('pointerdown')
    parts.resizer.dispatchEvent(down)
    expect(down.defaultPrevented).toBe(true)
    expect(parts.resizer.setPointerCapture).toHaveBeenCalledWith(1)
    expect(parts.split.classList.contains(RESIZING_CLASS)).toBe(true)

    // Another pointer is not the drag.
    document.dispatchEvent(pointer('pointermove', { pointerId: 2, clientY: 500 }))
    expect(parts.section.style.getPropertyValue('--sub-topic-source-height')).toBe('')

    document.dispatchEvent(pointer('pointermove', { clientY: 400 }))
    expect(parts.section.style.getPropertyValue('--sub-topic-source-height')).toBe('60.00%')
    expect(parts.resizer.getAttribute('aria-valuenow')).toBe('60')
    // Kept within the share the pane may take.
    document.dispatchEvent(pointer('pointermove', { clientY: 9999 }))
    expect(parts.section.style.getPropertyValue('--sub-topic-source-height')).toBe('80.00%')
    document.dispatchEvent(pointer('pointermove', { clientY: 0 }))
    expect(parts.section.style.getPropertyValue('--sub-topic-source-height')).toBe('15.00%')

    document.dispatchEvent(pointer('pointerup', { pointerId: 2 }))
    expect(stored()).toBeNull()
    document.dispatchEvent(pointer('pointerup'))
    expect(parts.resizer.releasePointerCapture).toHaveBeenCalledWith(1)
    expect(parts.split.classList.contains(RESIZING_CLASS)).toBe(false)
    expect(stored()).toEqual({ collapsed: false, height: MIN_SHARE, width: null })

    // The drag is over.
    document.dispatchEvent(pointer('pointermove', { clientY: 400 }))
    expect(parts.section.style.getPropertyValue('--sub-topic-source-height')).toBe('15.00%')
  })

  test('sets the width of the pane beside the messages', () => {
    const parts = build({ wide: true })
    start(parts)
    expect(parts.resizer.getAttribute('aria-orientation')).toBe('vertical')
    expect(parts.resizer.getAttribute('aria-valuenow')).toBe('45')

    // Not the main button; no pointer capture available.
    parts.resizer.dispatchEvent(pointer('pointerdown', { button: 2 }))
    document.dispatchEvent(pointer('pointermove', { clientX: 700 }))
    expect(parts.section.style.getPropertyValue('--sub-topic-source-width')).toBe('')

    parts.resizer.dispatchEvent(pointer('pointerdown'))
    document.dispatchEvent(pointer('pointermove', { clientX: 700 }))
    expect(parts.section.style.getPropertyValue('--sub-topic-source-width')).toBe('50.00%')
    expect(parts.section.style.getPropertyValue('--sub-topic-source-height')).toBe('')
    document.dispatchEvent(pointer('pointercancel'))
    expect(stored().width).toBe(0.5)
  })

  test('ignores a drag while the chat has no size', () => {
    const parts = build()
    parts.split.getBoundingClientRect = () => ({ top: 0, left: 0, height: 0, width: 0 })
    start(parts)
    expect(parts.resizer.getAttribute('aria-valuenow')).toBe('15')

    parts.resizer.dispatchEvent(pointer('pointerdown'))
    document.dispatchEvent(pointer('pointermove', { clientY: 100 }))
    expect(parts.section.style.getPropertyValue('--sub-topic-source-height')).toBe('')
  })

  test('moves with the keyboard along the axis it sits on', () => {
    const parts = build()
    start(parts)
    const height = () => parts.section.style.getPropertyValue('--sub-topic-source-height')
    const outer = jest.fn()
    parts.split.addEventListener('keydown', outer)

    const down = key('ArrowDown')
    parts.resizer.dispatchEvent(down)
    expect(down.defaultPrevented).toBe(true)
    expect(height()).toBe('42.00%')
    parts.resizer.dispatchEvent(key('ArrowUp', { shiftKey: true }))
    expect(height()).toBe('32.00%')
    parts.resizer.dispatchEvent(key('End'))
    expect(height()).toBe('80.00%')
    parts.resizer.dispatchEvent(key('Home'))
    expect(height()).toBe('15.00%')
    expect(stored().height).toBe(MIN_SHARE)
    expect(outer).not.toHaveBeenCalled()

    // Keys of the other axis, and any other key, are left alone.
    const other = key('ArrowRight')
    parts.resizer.dispatchEvent(other)
    parts.resizer.dispatchEvent(key('a'))
    expect(other.defaultPrevented).toBe(false)
    expect(height()).toBe('15.00%')
    expect(outer).toHaveBeenCalledTimes(2)

    parts.split.classList.add(WIDE_CLASS)
    parts.resizer.dispatchEvent(key('ArrowRight'))
    expect(parts.section.style.getPropertyValue('--sub-topic-source-width')).toBe('47.00%')
    parts.resizer.dispatchEvent(key('ArrowLeft'))
    expect(parts.section.style.getPropertyValue('--sub-topic-source-width')).toBe('45.00%')
  })

  test('goes back to the default size on a double click', () => {
    localStorage.setItem(STORAGE_KEY, JSON.stringify({ height: 0.6, width: 0.3 }))
    const parts = build()
    start(parts)
    expect(parts.section.style.getPropertyValue('--sub-topic-source-height')).toBe('60.00%')
    expect(parts.section.style.getPropertyValue('--sub-topic-source-width')).toBe('30.00%')

    parts.resizer.dispatchEvent(new Event('dblclick'))

    expect(parts.section.style.getPropertyValue('--sub-topic-source-height')).toBe('')
    expect(parts.section.style.getPropertyValue('--sub-topic-source-width')).toBe('30.00%')
    expect(stored()).toEqual({ collapsed: false, height: null, width: 0.3 })
  })

  test('stops listening once destroyed', () => {
    const parts = build()
    start(parts)
    parts.resizer.dispatchEvent(pointer('pointerdown'))

    frame.destroy()
    expect(parts.split.classList.contains(RESIZING_CLASS)).toBe(false)
    document.dispatchEvent(pointer('pointermove', { clientY: 400 }))
    parts.toggle.click()
    expect(parts.section.style.getPropertyValue('--sub-topic-source-height')).toBe('')
    expect(parts.section.classList.contains(COLLAPSED_CLASS)).toBe(false)
  })
})

describe('what is remembered', () => {
  test('is fitted to the share the pane may take', () => {
    expect(clampShare(0)).toBe(MIN_SHARE)
    expect(clampShare(1)).toBe(MAX_SHARE)
    expect(clampShare(0.5)).toBe(0.5)

    localStorage.setItem(STORAGE_KEY, JSON.stringify({ collapsed: 'yes', height: 5, width: 'wide' }))
    const parts = build()
    start(parts)
    expect(frame.collapsed).toBe(false)
    expect(frame.shares).toEqual({ height: MAX_SHARE, width: null })
  })

  test.each(['not json', 'null', '3'])('starts fresh from a stored %s', (value) => {
    localStorage.setItem(STORAGE_KEY, value)
    const parts = build()
    start(parts)
    expect(frame.collapsed).toBe(false)
    expect(frame.shares).toEqual({ height: null, width: null })
  })

  test('lasts for the page when the browser will not store it', () => {
    const parts = build()
    const win = {
      AbortController,
      localStorage: {
        getItem: () => { throw new Error('denied') },
        setItem: () => { throw new Error('denied') },
      },
    }
    start(parts, { win })

    parts.toggle.click()
    expect(frame.collapsed).toBe(true)
  })
})
