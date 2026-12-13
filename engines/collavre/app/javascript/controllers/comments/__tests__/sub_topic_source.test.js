/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const renderMarkdownInContainer = jest.fn()
jest.unstable_mockModule('../../../lib/utils/markdown', () => ({ renderMarkdownInContainer }))

const {
  default: SubTopicSource, HIGHLIGHT_NAME, WIDE_SPLIT_WIDTH, anchorRanges, paintAnchor, scrollToAnchor,
} = await import('../sub_topic_source')

const flush = () => new Promise(resolve => setTimeout(resolve, 0))

function chat() {
  document.body.innerHTML = `
    <div class="comments-split">
      <section class="sub-topic-source" hidden></section>
      <div id="comments-list"></div>
    </div>`
  return {
    split: document.querySelector('.comments-split'),
    pane: document.querySelector('.sub-topic-source'),
    list: document.getElementById('comments-list'),
  }
}

function reference({ id = 7, quote = 'second item', body = 'First item. The second item. Third.' } = {}) {
  const quoteAttr = quote === null ? '' : ` data-sub-topic-quote="${quote}"`
  return `<div class="comment-item sub-topic-reference" data-comment-id="${id}"${quoteAttr}><div class="comment-content">${body}</div></div>`
}

class FakeHighlight {
  constructor(...ranges) { this.ranges = ranges }
}

let source
beforeEach(() => {
  jest.clearAllMocks()
  global.Highlight = FakeHighlight
  global.CSS = { highlights: new Map() }
})

afterEach(() => {
  source?.disconnect()
  source = null
  delete global.ResizeObserver
  document.body.innerHTML = ''
})

describe('the quoted passage', () => {
  test('is found in the message body whatever its spacing', () => {
    const { pane } = chat()
    pane.innerHTML = reference({ quote: 'The  second\nitem.' })

    const ranges = anchorRanges(pane)

    expect(ranges.map(range => range.toString()).join('')).toBe('The second item.')
  })

  test('is nothing for a whole-message sub-topic, a changed message or an empty pane', () => {
    const { pane } = chat()
    expect(anchorRanges(pane)).toEqual([])
    pane.innerHTML = reference({ quote: null })
    expect(anchorRanges(pane)).toEqual([])
    pane.innerHTML = reference({ quote: 'no longer there' })
    expect(anchorRanges(pane)).toEqual([])
    pane.innerHTML = '<div class="comment-item sub-topic-reference" data-sub-topic-quote="x"></div>'
    expect(anchorRanges(pane)).toEqual([])
  })

  test('is painted as a highlight, which is dropped once the passage is gone', () => {
    const { pane } = chat()
    pane.innerHTML = reference()

    expect(paintAnchor(pane).length).toBe(1)
    expect(CSS.highlights.get(HIGHLIGHT_NAME)).toBeInstanceOf(FakeHighlight)

    pane.innerHTML = ''
    expect(paintAnchor(pane)).toEqual([])
    expect(CSS.highlights.has(HIGHLIGHT_NAME)).toBe(false)
  })

  test('is still located where highlights are not supported', () => {
    const { pane } = chat()
    pane.innerHTML = reference()
    for (const unsupported of [() => { delete global.CSS }, () => { global.CSS = {} }, () => { delete global.Highlight }]) {
      global.CSS = { highlights: new Map() }
      global.Highlight = FakeHighlight
      unsupported()
      expect(paintAnchor(pane).length).toBe(1)
    }
  })

  test('is scrolled into the upper part of the pane', () => {
    const { pane } = chat()
    Object.defineProperty(pane, 'clientHeight', { value: 200 })
    pane.getBoundingClientRect = () => ({ top: 100 })
    pane.scrollTop = 10

    scrollToAnchor(pane, [{ getBoundingClientRect: () => ({ top: 700 }) }])
    expect(pane.scrollTop).toBe(560)

    scrollToAnchor(pane, [{ getBoundingClientRect: () => ({ top: -1000 }) }])
    expect(pane.scrollTop).toBe(0)

    pane.scrollTop = 33
    scrollToAnchor(pane, [])
    scrollToAnchor(pane, [{}])
    expect(pane.scrollTop).toBe(33)
  })
})

describe('SubTopicSource', () => {
  test('takes the referenced message out of a loaded list, renders it and highlights the passage', () => {
    const { split, pane, list } = chat()
    source = new SubTopicSource({ split, pane, list })
    list.innerHTML = `${reference()}<div class="comment-item" data-comment-id="8"></div>`

    source.adopt(list)

    expect(pane.hidden).toBe(false)
    expect(pane.querySelector('.sub-topic-reference').dataset.commentId).toBe('7')
    expect(list.querySelectorAll('.comment-item').length).toBe(1)
    expect(renderMarkdownInContainer).toHaveBeenCalledWith(pane)
    expect(CSS.highlights.has(HIGHLIGHT_NAME)).toBe(true)
  })

  test('hides the pane for a list without a referenced message', () => {
    const { split, pane, list } = chat()
    source = new SubTopicSource({ split, pane, list })
    list.innerHTML = reference()
    source.adopt(list)
    list.innerHTML = '<div class="comment-item" data-comment-id="8"></div>'

    source.adopt(list)

    expect(pane.hidden).toBe(true)
    expect(pane.children.length).toBe(0)
    expect(renderMarkdownInContainer).toHaveBeenCalledTimes(1)
    expect(CSS.highlights.has(HIGHLIGHT_NAME)).toBe(false)
  })

  test('keeps the message of a sub-topic nobody has written in', async () => {
    const { split, pane, list } = chat()
    source = new SubTopicSource({ split, pane, list })
    list.innerHTML = `${reference()}<div class="comments-empty"></div>`

    source.adopt(list)
    await flush()

    expect(pane.hidden).toBe(false)
  })

  test('lets go of the message when the list goes back to loading or is emptied', async () => {
    const { split, pane, list } = chat()
    source = new SubTopicSource({ split, pane, list })
    for (const unloaded of ['<div class="comments-loading"></div>', '']) {
      list.innerHTML = `${reference()}<div class="comment-item" data-comment-id="8"></div>`
      source.adopt(list)
      await flush()
      expect(pane.hidden).toBe(false)

      list.innerHTML = unloaded
      if (!unloaded) list.replaceChildren()
      await flush()
      expect(pane.hidden).toBe(true)
      expect(pane.children.length).toBe(0)
    }
  })

  test('repaints a message re-rendered in place and hides the pane when it is deleted', async () => {
    const { split, pane, list } = chat()
    source = new SubTopicSource({ split, pane, list })
    list.innerHTML = `${reference()}<div class="comment-item" data-comment-id="8"></div>`
    source.adopt(list)
    await flush()
    const first = CSS.highlights.get(HIGHLIGHT_NAME)

    // An unrelated change (a reaction, a badge) leaves the highlight as is.
    pane.querySelector('.sub-topic-reference').appendChild(document.createElement('span'))
    await flush()
    expect(CSS.highlights.get(HIGHLIGHT_NAME)).toBe(first)

    pane.querySelector('.comment-content').textContent = 'Now the second item moved.'
    await flush()
    expect(CSS.highlights.get(HIGHLIGHT_NAME)).not.toBe(first)

    pane.querySelector('.sub-topic-reference').remove()
    await flush()
    expect(pane.hidden).toBe(true)
    expect(CSS.highlights.has(HIGHLIGHT_NAME)).toBe(false)
  })

  test('sits beside the messages in a wide chat and above them in a narrow one', () => {
    const { split, pane } = chat()
    let width = WIDE_SPLIT_WIDTH
    split.getBoundingClientRect = () => ({ width })
    let resized
    global.ResizeObserver = class {
      constructor(callback) { resized = callback }
      observe = jest.fn()
      disconnect = jest.fn()
    }

    source = new SubTopicSource({ split, pane })
    expect(split.classList.contains('comments-split--wide')).toBe(true)

    width = WIDE_SPLIT_WIDTH - 1
    resized()
    expect(split.classList.contains('comments-split--wide')).toBe(false)
    const observer = source.resizeObserver
    source.disconnect()
    expect(observer.disconnect).toHaveBeenCalled()
  })

  test('connects to a list controller that has the pane, passing it the pane\'s clicks and submits', () => {
    const { split, pane, list } = chat()
    const controller = {
      hasSplitTarget: true, hasSourcePaneTarget: true,
      splitTarget: split, sourcePaneTarget: pane, listTarget: list,
      handleClick: jest.fn(), handleSubmit: jest.fn(),
    }

    source = SubTopicSource.connect(controller)
    pane.dispatchEvent(new Event('click'))
    pane.dispatchEvent(new Event('submit'))
    expect(controller.handleClick).toHaveBeenCalledTimes(1)
    expect(controller.handleSubmit).toHaveBeenCalledTimes(1)

    source.disconnect()
    pane.dispatchEvent(new Event('click'))
    expect(controller.handleClick).toHaveBeenCalledTimes(1)

    expect(SubTopicSource.connect({ ...controller, hasSplitTarget: false })).toBeNull()
    expect(SubTopicSource.connect({ ...controller, hasSourcePaneTarget: false })).toBeNull()
  })
})
