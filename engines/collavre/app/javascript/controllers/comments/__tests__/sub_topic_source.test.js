/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const renderMarkdownInContainer = jest.fn()
jest.unstable_mockModule('../../../lib/utils/markdown', () => ({ renderMarkdownInContainer }))

const {
  default: SubTopicSource, HIGHLIGHT_NAME, WIDE_SPLIT_WIDTH, anchorRanges, paintAnchor, scrollToAnchor,
} = await import('../sub_topic_source')

const flush = () => new Promise(resolve => setTimeout(resolve, 0))

// `section` is the whole pane, `pane` the scrolling body holding the message.
function chat() {
  document.body.innerHTML = `
    <div class="comments-split">
      <section class="sub-topic-source" hidden>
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
  return {
    split: document.querySelector('.comments-split'),
    section: document.querySelector('.sub-topic-source'),
    pane: document.querySelector('.sub-topic-source-body'),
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
  localStorage.clear()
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
    const { split, section, pane, list } = chat()
    source = new SubTopicSource({ split, pane: section, list })
    list.innerHTML = `${reference()}<div class="comment-item" data-comment-id="8"></div>`

    source.adopt(list)

    expect(section.hidden).toBe(false)
    expect(pane.querySelector('.sub-topic-reference').dataset.commentId).toBe('7')
    expect(list.querySelectorAll('.comment-item').length).toBe(1)
    expect(renderMarkdownInContainer).toHaveBeenCalledWith(pane)
    expect(CSS.highlights.has(HIGHLIGHT_NAME)).toBe(true)
  })

  test('hides the pane for a list without a referenced message', () => {
    const { split, section, pane, list } = chat()
    source = new SubTopicSource({ split, pane: section, list })
    list.innerHTML = reference()
    source.adopt(list)
    list.innerHTML = '<div class="comment-item" data-comment-id="8"></div>'

    source.adopt(list)

    expect(section.hidden).toBe(true)
    expect(pane.children.length).toBe(0)
    expect(renderMarkdownInContainer).toHaveBeenCalledTimes(1)
    expect(CSS.highlights.has(HIGHLIGHT_NAME)).toBe(false)
  })

  test('keeps the message of a sub-topic nobody has written in', async () => {
    const { split, section, pane, list } = chat()
    source = new SubTopicSource({ split, pane: section, list })
    list.innerHTML = `${reference()}<div class="comments-empty"></div>`

    source.adopt(list)
    await flush()

    expect(section.hidden).toBe(false)
  })

  test('lets go of the message when the list goes back to loading or the chat closes', async () => {
    const { split, section, pane, list } = chat()
    source = new SubTopicSource({ split, pane: section, list })
    for (const leave of [() => { list.innerHTML = '<div class="comments-loading"></div>' }, () => source.clear()]) {
      list.innerHTML = `${reference()}<div class="comment-item" data-comment-id="8"></div>`
      source.adopt(list)
      await flush()
      expect(section.hidden).toBe(false)

      leave()
      await flush()
      expect(section.hidden).toBe(true)
      expect(pane.children.length).toBe(0)
    }
  })

  test('keeps the message when the last reply is deleted', async () => {
    const { split, section, pane, list } = chat()
    source = new SubTopicSource({ split, pane: section, list })
    list.innerHTML = `${reference()}<div class="comment-item" data-comment-id="8"></div>`
    source.adopt(list)
    await flush()

    list.querySelector('.comment-item').remove()
    await flush()

    expect(list.children.length).toBe(0)
    expect(section.hidden).toBe(false)
    expect(pane.querySelector('.sub-topic-reference')).not.toBeNull()
    expect(CSS.highlights.get(HIGHLIGHT_NAME).ranges.join('')).toBe('second item')
  })

  test('repaints a message re-rendered in place and hides the pane when it is deleted', async () => {
    const { split, section, pane, list } = chat()
    source = new SubTopicSource({ split, pane: section, list })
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
    expect(section.hidden).toBe(true)
    expect(CSS.highlights.has(HIGHLIGHT_NAME)).toBe(false)
  })

  test('keeps the message when a live update replaces it with an ordinary copy', async () => {
    const { split, section, pane, list } = chat()
    source = new SubTopicSource({ split, pane: section, list })
    list.innerHTML = reference().replace('</div></div>', '</div><div class="comment-topic-link sub-topic-reference-source">in #Plan</div></div>')
    source.adopt(list)
    await flush()
    const first = CSS.highlights.get(HIGHLIGHT_NAME)
    renderMarkdownInContainer.mockClear()

    const replace = (html) => {
      const template = document.createElement('template')
      template.innerHTML = html
      pane.firstElementChild.replaceWith(template.content.firstElementChild)
    }
    replace(`<div class="comment-item" data-comment-id="7">
      <div class="comment-select"></div>
      <div class="comment-content">Edited: the second item stays.</div>
      <div class="comment-topic-link">#Plan</div>
    </div>`)
    await flush()

    const copy = pane.querySelector('.sub-topic-reference')
    expect(section.hidden).toBe(false)
    expect(copy.dataset.subTopicQuote).toBe('second item')
    expect(copy.querySelector('.comment-select')).toBeNull()
    expect([...copy.querySelectorAll('.comment-topic-link')].map(link => link.textContent)).toEqual(['in #Plan'])
    expect(renderMarkdownInContainer).toHaveBeenCalledWith(pane)
    expect(CSS.highlights.get(HIGHLIGHT_NAME)).not.toBe(first)

    // A copy without a topic link gets the link at its end.
    replace('<div class="comment-item" data-comment-id="7"><div class="comment-content">Again</div></div>')
    await flush()
    expect(pane.querySelector('.sub-topic-reference').lastElementChild.textContent).toBe('in #Plan')

    // Another message taking its place is not the reference.
    replace('<div class="comment-item" data-comment-id="9"><div class="comment-content">Other</div></div>')
    await flush()
    expect(section.hidden).toBe(true)
  })

  test('repaints the passage when a live update replaces the message with the same text', async () => {
    const { split, section, pane, list } = chat()
    source = new SubTopicSource({ split, pane: section, list })
    list.innerHTML = reference()
    source.adopt(list)
    await flush()
    const first = CSS.highlights.get(HIGHLIGHT_NAME)

    // Another sub-topic was started: the message is re-rendered, body unchanged.
    const template = document.createElement('template')
    template.innerHTML = '<div class="comment-item" data-comment-id="7"><div class="comment-content">First item. The second item. Third.</div></div>'
    pane.firstElementChild.replaceWith(template.content.firstElementChild)
    await flush()

    const repainted = CSS.highlights.get(HIGHLIGHT_NAME)
    expect(repainted).not.toBe(first)
    expect(repainted.ranges.map(range => range.toString()).join('')).toBe('second item')
    expect(pane.contains(repainted.ranges[0].startContainer)).toBe(true)

    // Only the body's nodes replaced, the message element kept.
    const body = pane.querySelector('.comment-content')
    body.innerHTML = body.innerHTML
    await flush()
    expect(CSS.highlights.get(HIGHLIGHT_NAME)).not.toBe(repainted)
    expect(CSS.highlights.get(HIGHLIGHT_NAME).ranges.map(range => range.toString()).join('')).toBe('second item')
  })

  test('marks a whole-message reference again without a quote or a link', async () => {
    const { split, section, pane, list } = chat()
    source = new SubTopicSource({ split, pane: section, list })
    list.innerHTML = reference({ quote: null })
    source.adopt(list)
    await flush()

    pane.innerHTML = '<div class="comment-item" data-comment-id="7"><div class="comment-content">Edited</div></div>'
    await flush()

    const copy = pane.querySelector('.sub-topic-reference')
    expect(section.hidden).toBe(false)
    expect(copy.dataset.subTopicQuote).toBeUndefined()
    expect(copy.children.length).toBe(1)

    // Once let go of, a stray copy is not adopted.
    source.clear()
    pane.innerHTML = '<div class="comment-item" data-comment-id="7"></div>'
    await flush()
    expect(section.hidden).toBe(true)
  })

  test('sits beside the messages in a wide chat and above them in a narrow one', () => {
    const { split, section } = chat()
    let width = WIDE_SPLIT_WIDTH
    split.getBoundingClientRect = () => ({ width })
    let resized
    global.ResizeObserver = class {
      constructor(callback) { resized = callback }
      observe = jest.fn()
      disconnect = jest.fn()
    }

    source = new SubTopicSource({ split, pane: section })
    expect(split.classList.contains('comments-split--wide')).toBe(true)

    width = WIDE_SPLIT_WIDTH - 1
    resized()
    expect(split.classList.contains('comments-split--wide')).toBe(false)
    const observer = source.resizeObserver
    source.disconnect()
    expect(observer.disconnect).toHaveBeenCalled()
  })

  test('connects to a list controller that has the pane, passing it the pane\'s clicks and submits', () => {
    const { split, section, pane, list } = chat()
    const controller = {
      hasSplitTarget: true, hasSourcePaneTarget: true,
      splitTarget: split, sourcePaneTarget: section, listTarget: list,
      handleClick: jest.fn(), handleSubmit: jest.fn(),
    }

    source = SubTopicSource.connect(controller)
    section.dispatchEvent(new Event('click'))
    section.dispatchEvent(new Event('submit'))
    expect(controller.handleClick).toHaveBeenCalledTimes(1)
    expect(controller.handleSubmit).toHaveBeenCalledTimes(1)

    source.disconnect()
    section.dispatchEvent(new Event('click'))
    expect(controller.handleClick).toHaveBeenCalledTimes(1)

    expect(SubTopicSource.connect({ ...controller, hasSplitTarget: false })).toBeNull()
    expect(SubTopicSource.connect({ ...controller, hasSourcePaneTarget: false })).toBeNull()
  })

  test('names the message in the header: who wrote it, when, and a link to its topic', async () => {
    const { split, section, list } = chat()
    source = new SubTopicSource({ split, pane: section, list })
    list.innerHTML = reference().replace('<div class="comment-content">', `
      <div class="comment-byline"><strong> Ada </strong><span>· <time datetime="2026-01-01">1 day ago</time></span></div>
      <div class="comment-content">`).replace('</div></div>', `</div>
      <div class="comment-topic-link sub-topic-reference-source">
        <a href="#" class="comment-topic-switch" data-topic-id="1" data-comment-id="7" data-short-label="Open in #Plan">Original message · open in #Plan</a>
      </div></div>`)

    source.adopt(list)

    expect(section.querySelector('.sub-topic-source-meta').textContent).toBe('Ada · 1 day ago')
    expect(section.querySelector('.sub-topic-source-meta time').getAttribute('datetime')).toBe('2026-01-01')
    const link = section.querySelector('.sub-topic-source-link .comment-topic-switch')
    expect(link.textContent).toBe('Open in #Plan')
    expect(link.dataset.commentId).toBe('7')
    expect(section.querySelector('.sub-topic-source-preview').textContent).toBe('second item')

    // The header empties with the pane.
    source.clear()
    expect(section.querySelector('.sub-topic-source-meta').childNodes.length).toBe(0)
    expect(section.querySelector('.sub-topic-source-link').childNodes.length).toBe(0)
    expect(section.querySelector('.sub-topic-source-preview').textContent).toBe('')
  })

  test('a folded pane brings the passage into view once it is unfolded', () => {
    localStorage.setItem('collavre:sub-topic-source', JSON.stringify({ collapsed: true }))
    const { split, section, pane, list } = chat()
    Object.defineProperty(pane, 'clientHeight', { value: 200 })
    source = new SubTopicSource({ split, pane: section, list })
    list.innerHTML = reference()
    source.adopt(list)
    const range = source.ranges[0]
    range.getBoundingClientRect = () => ({ top: 500 })
    pane.getBoundingClientRect = () => ({ top: 0 })

    expect(section.classList.contains('sub-topic-source--collapsed')).toBe(true)
    expect(pane.scrollTop).toBe(0)

    section.querySelector('.sub-topic-source-toggle').click()
    expect(pane.scrollTop).toBe(450)

    // Folding and unfolding again keeps the place the reader scrolled to.
    pane.scrollTop = 120
    section.querySelector('.sub-topic-source-toggle').click()
    pane.scrollTop = 0
    section.querySelector('.sub-topic-source-toggle').click()
    expect(pane.scrollTop).toBe(120)
  })

  test('turns the divider when the chat changes between narrow and wide', () => {
    const { split, section } = chat()
    let width = WIDE_SPLIT_WIDTH - 1
    split.getBoundingClientRect = () => ({ width, height: 0 })
    source = new SubTopicSource({ split, pane: section })
    const resizer = split.querySelector('.sub-topic-source-resizer')
    expect(resizer.getAttribute('aria-orientation')).toBe('horizontal')

    width = WIDE_SPLIT_WIDTH
    source.layout()
    expect(resizer.getAttribute('aria-orientation')).toBe('vertical')
  })
})
