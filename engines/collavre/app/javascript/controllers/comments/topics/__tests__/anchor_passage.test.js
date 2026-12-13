/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { findPassageRange, markPassage, clearPassage } from '../anchor_passage'

function panelWith(quote, body = '<ul><li>First item</li><li>Second <b>bold</b> item</li></ul><p>Third</p>') {
    const panel = document.createElement('div')
    panel.innerHTML = `<div class="sub-topic-anchor">
        <blockquote class="sub-topic-anchor-quote"></blockquote>
        <div class="sub-topic-anchor-content">${body}</div>
      </div>`
    if (quote !== undefined) panel.querySelector('.sub-topic-anchor').dataset.anchorQuote = quote
    document.body.replaceChildren(panel)
    return panel
}

function installHighlights() {
    const registry = new Map()
    global.Highlight = class { constructor(range) { this.range = range } }
    global.CSS = { highlights: registry }
    return registry
}

afterEach(() => {
    delete global.Highlight
    delete global.CSS
    document.body.replaceChildren()
})

describe('findPassageRange', () => {
    test('finds a passage that spans elements, ignoring whitespace differences', () => {
        const content = panelWith().querySelector('.sub-topic-anchor-content')

        const range = findPassageRange(content, 'Second bold\n item\nThird')

        expect(range.toString()).toBe('Second bold itemThird')
    })

    test('returns nothing for a blank quote or a passage that is no longer there', () => {
        const content = panelWith().querySelector('.sub-topic-anchor-content')

        expect(findPassageRange(content, '')).toBeNull()
        expect(findPassageRange(content, undefined)).toBeNull()
        expect(findPassageRange(content, 'Rewritten')).toBeNull()
    })
})

describe('markPassage', () => {
    test('highlights the passage, hides the fallback quote and scrolls to it', () => {
        const registry = installHighlights()
        const panel = panelWith('Second bold item')
        Object.defineProperty(panel, 'clientHeight', { value: 300 })
        panel.getBoundingClientRect = () => ({ top: 100 })
        Range.prototype.getBoundingClientRect = jest.fn(() => ({ top: 500 }))

        expect(markPassage(panel)).toBe(true)

        expect(registry.get('sub-topic-passage').range.toString()).toBe('Second bold item')
        expect(panel.querySelector('.sub-topic-anchor-quote').hidden).toBe(true)
        expect(panel.scrollTop).toBe(300)
        delete Range.prototype.getBoundingClientRect

        clearPassage()
        expect(registry.size).toBe(0)
    })

    test('marks without scrolling when ranges cannot be measured, and without a fallback quote', () => {
        const registry = installHighlights()
        const panel = panelWith('Third')
        panel.querySelector('.sub-topic-anchor-quote').remove()

        expect(markPassage(panel)).toBe(true)
        expect(registry.size).toBe(1)
        expect(panel.scrollTop).toBe(0)
    })

    test('keeps the fallback quote when the passage is gone, replacing an earlier highlight', () => {
        const registry = installHighlights()
        markPassage(panelWith('Third'))
        const panel = panelWith('Rewritten')

        expect(markPassage(panel)).toBe(false)

        expect(registry.size).toBe(0)
        expect(panel.querySelector('.sub-topic-anchor-quote').hidden).toBe(false)
    })

    test('does nothing without highlight support, a quote or an original', () => {
        expect(markPassage(panelWith('Third'))).toBe(false)
        global.Highlight = class {}
        expect(markPassage(panelWith('Third'))).toBe(false)
        expect(() => clearPassage()).not.toThrow()

        installHighlights()
        expect(markPassage(panelWith(undefined))).toBe(false)
        expect(markPassage(document.createElement('div'))).toBeFalsy()
    })
})
