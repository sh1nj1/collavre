import { renderMarkdownInContainer } from '../../lib/utils/markdown'
import { bodyText, domRangesAt, findTextIn } from '../../lib/quote_text_ranges'
import SubTopicSourceFrame, { WIDE_CLASS } from './sub_topic_source_frame'

// The message a sub-topic was started from, shown in its own pane beside the
// sub-topic's messages (to the side in a wide chat, above them in a narrow
// one) so it stays in view however long the discussion gets. The server sends
// it leading the list (Comments::SubTopicReference, asked for with
// source_pane); it is moved into the pane, scrolled to the passage the
// sub-topic is about, and that passage stays highlighted. The pane's header,
// folding and size are the frame's (./sub_topic_source_frame).

export const HIGHLIGHT_NAME = 'sub-topic-anchor'
// The chat width from which the pane sits beside the messages.
export const WIDE_SPLIT_WIDTH = 720
const REFERENCE_CLASS = 'sub-topic-reference'
const REFERENCE_SELECTOR = `.comment-item.${REFERENCE_CLASS}`
const SOURCE_LINK_SELECTOR = '.sub-topic-reference-source'
const BODY_SELECTOR = '.comment-content'
const SPLIT_SELECTOR = '.comments-split'

function highlights() {
  return typeof CSS !== 'undefined' && CSS.highlights && typeof Highlight !== 'undefined' ? CSS.highlights : null
}

// DOM ranges of the quoted passage inside the pane; empty when the sub-topic
// is about the whole message or the passage is no longer in it.
export function anchorRanges(pane) {
  const reference = pane.querySelector(REFERENCE_SELECTOR)
  const body = reference?.querySelector(BODY_SELECTOR)
  const quote = reference?.dataset.subTopicQuote
  if (!body || !quote) return []

  return findTextIn([body], quote).flatMap(({ start, end }) => domRangesAt(body, start, end))
}

export function paintAnchor(pane) {
  const ranges = anchorRanges(pane)
  const registry = highlights()
  if (registry) {
    if (ranges.length) registry.set(HIGHLIGHT_NAME, new Highlight(...ranges))
    else registry.delete(HIGHLIGHT_NAME)
  }
  return ranges
}

// Brings the passage to the upper part of the pane, leaving a little of what
// precedes it in view.
export function scrollToAnchor(pane, ranges) {
  const rect = ranges[0]?.getBoundingClientRect?.()
  if (!rect) return

  const offset = rect.top - pane.getBoundingClientRect().top
  pane.scrollTop = Math.max(0, pane.scrollTop + offset - pane.clientHeight / 4)
}

// The text the highlight was last painted for: a re-rendered message (an edit,
// a new version, markdown finishing) must be painted again.
function paintedState(pane) {
  const reference = pane.querySelector(REFERENCE_SELECTOR)
  return reference ? `${reference.dataset.commentId}:${bodyText(reference.querySelector(BODY_SELECTOR))}` : ''
}

// What the server marks the referenced message with. A live update re-renders
// the message as an ordinary one, so this is kept to mark the copy again.
function identityOf(reference) {
  if (!reference) return null

  return {
    id: reference.dataset.commentId,
    quote: reference.dataset.subTopicQuote,
    sourceLink: reference.querySelector(SOURCE_LINK_SELECTOR),
  }
}

// Marks the re-rendered copy of the referenced message as the reference: it
// loses its bulk-selection box and gets the quote and the link to its topic.
function restoreIdentity(pane, { id, quote, sourceLink }) {
  const copy = [...pane.querySelectorAll('.comment-item')].find(item => item.dataset.commentId === id)
  if (!copy) return false

  copy.classList.add(REFERENCE_CLASS)
  if (quote) copy.dataset.subTopicQuote = quote
  copy.querySelector('.comment-select')?.remove()
  if (sourceLink) {
    const link = sourceLink.cloneNode(true)
    const topicLink = copy.querySelector(':scope > .comment-topic-link')
    if (topicLink) topicLink.replaceWith(link)
    else copy.appendChild(link)
  }
  return true
}

// Ranges are live: once the nodes they were made in are replaced (a broadcast
// re-rendering the message with the same text) they collapse or leave the
// pane, and the highlight they back no longer shows anything.
function lostRanges(pane, ranges) {
  return ranges.some(range => range.collapsed || !pane.contains(range.startContainer))
}

// Showing its loading indicator. An empty list is not a sign of anything: it
// is also what deleting the last reply of an open sub-topic leaves, so a chat
// that closes says so itself (clear).
function isUnloaded(list) {
  return Boolean(list.querySelector('.comments-loading'))
}

// Puts a rendered comment where its earlier copy is, or at the end of the
// list. The message a sub-topic was started from sits in the pane beside the
// list, so an edit of it is looked up across both. Says whether the list is
// what changed: its empty state is not about a message in the pane.
export function placeComment(listElement, commentElement) {
  const scope = listElement.closest(SPLIT_SELECTOR) || listElement
  const existing = scope.querySelector(`#${commentElement.id}`)
  if (existing) existing.replaceWith(commentElement)
  else listElement.appendChild(commentElement)
  return listElement.contains(commentElement)
}

export default class SubTopicSource {
  // For a comments list controller whose chat has the pane; null otherwise.
  // The message in the pane is an ordinary one, so its buttons and forms are
  // handled by the list's own handlers.
  static connect(list) {
    if (!list.hasSplitTarget || !list.hasSourcePaneTarget) return null

    return new SubTopicSource({
      split: list.splitTarget,
      pane: list.sourcePaneTarget,
      list: list.listTarget,
      handlers: { click: list.handleClick, submit: list.handleSubmit },
    })
  }

  // `pane` is the whole pane; the message sits in its scrolling body, which
  // is what `this.pane` is from here on.
  constructor({ split, pane: section, list = null, handlers = {} }) {
    this.split = split
    this.section = section
    this.frame = new SubTopicSourceFrame({ split, frame: section, onExpand: () => this.expanded() })
    const pane = this.frame.body
    this.pane = pane
    this.handlers = Object.entries(handlers)
    this.painted = ''
    this.ranges = []
    this.identity = null
    this.pendingScroll = false
    // The header's link to the message's topic is handled like the message's.
    this.handlers.forEach(([type, handler]) => section.addEventListener(type, handler))
    this.observer = new MutationObserver(() => this.refresh())
    this.observer.observe(pane, { childList: true, subtree: true, characterData: true })
    // A list that went back to its loading state is fetching another chat or
    // topic, so the message of the one being left goes with it.
    this.listObserver = new MutationObserver(() => { if (isUnloaded(list)) this.clear() })
    if (list) this.listObserver.observe(list, { childList: true })
    this.resizeObserver = typeof ResizeObserver === 'undefined' ? null : new ResizeObserver(() => this.layout())
    this.resizeObserver?.observe(split)
    this.layout()
  }

  disconnect() {
    this.handlers.forEach(([type, handler]) => this.section.removeEventListener(type, handler))
    this.frame.destroy()
    this.observer.disconnect()
    this.listObserver.disconnect()
    this.resizeObserver?.disconnect()
    highlights()?.delete(HIGHLIGHT_NAME)
  }

  layout() {
    this.split.classList.toggle(WIDE_CLASS, this.split.getBoundingClientRect().width >= WIDE_SPLIT_WIDTH)
    this.frame.announce()
  }

  // Takes the referenced message out of a freshly loaded list. A list without
  // one (any other topic) empties and hides the pane.
  adopt(list) {
    const reference = list.querySelector(REFERENCE_SELECTOR)
    this.pane.replaceChildren(...(reference ? [reference] : []))
    // Taking the only message out leaves the list empty; that is this load,
    // not the chat being left.
    this.listObserver.takeRecords()
    if (reference) renderMarkdownInContainer(this.pane)
    this.identity = identityOf(reference)
    this.painted = ''
    this.refresh({ scroll: true })
  }

  // The chat was closed.
  clear() {
    this.identity = null
    this.pane.replaceChildren()
    this.refresh()
  }

  // Also runs when the pane changes under it: the message was re-rendered by
  // a broadcast (marked as the reference again, repainted) or deleted (hide).
  refresh({ scroll = false } = {}) {
    if (this.identity && !this.pane.querySelector(REFERENCE_SELECTOR) && restoreIdentity(this.pane, this.identity)) {
      renderMarkdownInContainer(this.pane)
    }
    const state = paintedState(this.pane)
    this.section.hidden = !state
    if (state === this.painted && !scroll && !lostRanges(this.pane, this.ranges)) return

    this.painted = state
    this.frame.render(this.pane.querySelector(REFERENCE_SELECTOR))
    this.ranges = paintAnchor(this.pane)
    // A folded pane has nothing to scroll; the passage is brought into view
    // once it is unfolded.
    if (scroll) this.pendingScroll = true
    if (!this.frame.collapsed) this.expanded()
  }

  // The pane shows its message: unfolded, or loaded while unfolded.
  expanded() {
    if (!this.pendingScroll) return

    this.pendingScroll = false
    scrollToAnchor(this.pane, this.ranges)
  }
}
