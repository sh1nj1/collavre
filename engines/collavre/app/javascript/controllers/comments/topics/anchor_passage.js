// Marks the passage a sub-topic is about inside its pinned original message.
// The passage was captured from a text selection, so it is matched against
// the rendered text ignoring whitespace (a selection across list items or
// table cells carries line breaks the DOM text does not).

const HIGHLIGHT_NAME = 'sub-topic-passage'

export function findPassageRange(root, quote) {
    const needle = (quote || '').replace(/\s+/g, '')
    if (!needle) return null

    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT)
    const positions = []
    let haystack = ''
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
        const text = node.nodeValue
        for (let offset = 0; offset < text.length; offset++) {
            if (/\s/.test(text[offset])) continue
            haystack += text[offset]
            positions.push([node, offset])
        }
    }

    const start = haystack.indexOf(needle)
    if (start < 0) return null

    const [endNode, endOffset] = positions[start + needle.length - 1]
    const range = document.createRange()
    range.setStart(...positions[start])
    range.setEnd(endNode, endOffset + 1)
    return range
}

function highlightRegistry() {
    return typeof Highlight === 'undefined' ? null : globalThis.CSS?.highlights || null
}

export function clearPassage() {
    highlightRegistry()?.delete(HIGHLIGHT_NAME)
}

// Brings the passage to the upper third of the panel, which scrolls on its own.
function scrollToRange(panel, range) {
    if (!range.getBoundingClientRect) return

    const offset = range.getBoundingClientRect().top - panel.getBoundingClientRect().top
    panel.scrollTop += offset - panel.clientHeight / 3
}

// Marks the quoted passage in the full original and scrolls it into view.
// When it cannot be marked (the original was edited since, or the browser has
// no highlight support) the separate quote block above the original stays.
export function markPassage(panel) {
    clearPassage()
    const content = panel.querySelector('.sub-topic-anchor-content')
    const quote = panel.querySelector('.sub-topic-anchor')?.dataset.anchorQuote
    const registry = highlightRegistry()
    const range = content && registry && findPassageRange(content, quote)
    if (!range) return false

    registry.set(HIGHLIGHT_NAME, new Highlight(range))
    panel.querySelector('.sub-topic-anchor-quote')?.setAttribute('hidden', '')
    scrollToRange(panel, range)
    return true
}
