import { bodyText } from '../../lib/quote_text_ranges'

// The frame around the message a sub-topic was started from
// (./sub_topic_source): a header naming it (who wrote it, when, a link to it
// in its own topic), a button that folds it down to one line of the passage,
// and a divider that sets how much of the chat it takes. Folded or not, and
// the share it takes, are remembered in this browser across chats.

export const STORAGE_KEY = 'collavre:sub-topic-source'
export const WIDE_CLASS = 'comments-split--wide'
export const COLLAPSED_CLASS = 'sub-topic-source--collapsed'
export const RESIZING_CLASS = 'comments-split--resizing'
// The share of the chat the pane may take.
export const MIN_SHARE = 0.15
export const MAX_SHARE = 0.8
const KEY_STEP = 0.02
const KEY_STEP_LARGE = 0.1
const PREVIEW_LENGTH = 200
const SOURCE_LINK_SELECTOR = '.sub-topic-reference-source .comment-topic-switch'

// The pane is above the messages in a narrow chat (the divider sets its
// height) and left of them in a wide one (its width).
const NARROW = {
  name: 'height', property: '--sub-topic-source-height', orientation: 'horizontal',
  start: 'top', pointer: 'clientY', grow: 'ArrowDown', shrink: 'ArrowUp',
}
const WIDE = {
  name: 'width', property: '--sub-topic-source-width', orientation: 'vertical',
  start: 'left', pointer: 'clientX', grow: 'ArrowRight', shrink: 'ArrowLeft',
}

// Rounded, so that steps add up to the bounds they stop at.
export function clampShare(share) {
  return Math.round(Math.min(Math.max(share, MIN_SHARE), MAX_SHARE) * 10000) / 10000
}

function storedShare(value) {
  return typeof value === 'number' && Number.isFinite(value) ? clampShare(value) : null
}

function readState(win) {
  try {
    const state = JSON.parse(win.localStorage.getItem(STORAGE_KEY))
    return state && typeof state === 'object' ? state : {}
  } catch {
    return {}
  }
}

function storeState(win, state) {
  try {
    win.localStorage.setItem(STORAGE_KEY, JSON.stringify(state))
  } catch {
    // Private mode or a full quota: the choice just lasts for this page.
  }
}

// Who wrote the message and when, as its own byline says.
function bylineNodes(reference) {
  const byline = reference?.querySelector('.comment-byline')
  const name = byline?.querySelector('strong')?.textContent.trim()
  if (!name) return []

  const author = reference.ownerDocument.createElement('strong')
  author.textContent = name
  const time = byline.querySelector('time')
  return time ? [author, ' · ', time.cloneNode(true)] : [author]
}

// The message's link to its own topic, with the label the header has room for.
function sourceLinkNodes(reference) {
  const link = reference?.querySelector(SOURCE_LINK_SELECTOR)
  if (!link) return []

  const copy = link.cloneNode(true)
  if (link.dataset.shortLabel) copy.textContent = link.dataset.shortLabel
  return [copy]
}

// One line standing for the message while it is folded: the passage the
// sub-topic is about, else how the message starts.
export function previewOf(reference) {
  const text = reference?.dataset.subTopicQuote || bodyText(reference?.querySelector('.comment-content'))
  return text.replace(/\s+/gu, ' ').trim().slice(0, PREVIEW_LENGTH)
}

export default class SubTopicSourceFrame {
  constructor({ split, frame, win = window, onExpand = () => {} }) {
    Object.assign(this, { split, frame, win, onExpand })
    this.body = frame.querySelector('.sub-topic-source-body')
    this.toggleButton = frame.querySelector('.sub-topic-source-toggle')
    this.meta = frame.querySelector('.sub-topic-source-meta')
    this.preview = frame.querySelector('.sub-topic-source-preview')
    this.link = frame.querySelector('.sub-topic-source-link')
    this.resizer = split.querySelector('.sub-topic-source-resizer')

    const state = readState(win)
    this.collapsed = state.collapsed === true
    this.shares = { height: storedShare(state.height), width: storedShare(state.width) }
    this.dragging = null
    this.scrollTop = 0
    this.listening = new win.AbortController()
    this.listen()
    this.apply()
  }

  listen() {
    const { signal } = this.listening
    const doc = this.frame.ownerDocument
    this.toggleButton.addEventListener('click', event => this.toggle(event), { signal })
    this.resizer.addEventListener('pointerdown', event => this.startDrag(event), { signal })
    this.resizer.addEventListener('keydown', event => this.keydown(event), { signal })
    this.resizer.addEventListener('dblclick', () => this.resetShare(), { signal })
    // The document, not the divider, follows the drag: pointer capture is not
    // always granted, and the pointer soon leaves the thin divider.
    doc.addEventListener('pointermove', event => this.drag(event), { signal })
    doc.addEventListener('pointerup', event => this.endDrag(event), { signal })
    doc.addEventListener('pointercancel', event => this.endDrag(event), { signal })
  }

  destroy() {
    this.listening.abort()
    this.split.classList.remove(RESIZING_CLASS)
  }

  get axis() {
    return this.split.classList.contains(WIDE_CLASS) ? WIDE : NARROW
  }

  // The share of the chat the pane takes along the axis the divider moves on:
  // the user's choice, else what the stylesheet gives it.
  get currentShare() {
    const { name } = this.axis
    const chosen = this.shares[name]
    if (chosen !== null) return chosen

    const whole = this.split.getBoundingClientRect()[name]
    return whole ? clampShare(this.frame.getBoundingClientRect()[name] / whole) : MIN_SHARE
  }

  // Fills the header for the message in the pane; empties it without one.
  render(reference) {
    this.meta.replaceChildren(...bylineNodes(reference))
    this.link.replaceChildren(...sourceLinkNodes(reference))
    this.preview.textContent = previewOf(reference)
  }

  apply() {
    this.frame.classList.toggle(COLLAPSED_CLASS, this.collapsed)
    const label = this.collapsed ? this.toggleButton.dataset.expandLabel : this.toggleButton.dataset.collapseLabel
    this.toggleButton.setAttribute('aria-expanded', String(!this.collapsed))
    this.toggleButton.setAttribute('aria-label', label || '')
    this.toggleButton.title = label || ''
    for (const { name, property } of [NARROW, WIDE]) {
      const share = this.shares[name]
      if (share === null) this.frame.style.removeProperty(property)
      else this.frame.style.setProperty(property, `${(share * 100).toFixed(2)}%`)
    }
    this.announce()
  }

  // What the divider says of itself; also after the chat changes between
  // narrow and wide, which turns the divider.
  announce() {
    this.resizer.setAttribute('aria-orientation', this.axis.orientation)
    this.resizer.setAttribute('aria-valuemin', String(MIN_SHARE * 100))
    this.resizer.setAttribute('aria-valuemax', String(MAX_SHARE * 100))
    this.resizer.setAttribute('aria-valuenow', String(Math.round(this.currentShare * 100)))
  }

  store() {
    storeState(this.win, { collapsed: this.collapsed, ...this.shares })
  }

  toggle(event) {
    // The chat's own click handling has nothing to do with this button.
    event.stopPropagation()
    if (!this.collapsed) this.scrollTop = this.body.scrollTop
    this.collapsed = !this.collapsed
    this.apply()
    this.store()
    if (this.collapsed) return

    // A folded body does not keep its place.
    this.body.scrollTop = this.scrollTop
    this.onExpand()
  }

  resizeTo(share) {
    this.shares[this.axis.name] = clampShare(share)
    this.apply()
  }

  // Back to what the stylesheet gives.
  resetShare() {
    this.shares[this.axis.name] = null
    this.apply()
    this.store()
  }

  startDrag(event) {
    if (event.button !== 0) return
    event.preventDefault()
    this.dragging = event.pointerId
    this.resizer.setPointerCapture?.(event.pointerId)
    // Dragging across the messages must not select their text.
    this.split.classList.add(RESIZING_CLASS)
  }

  drag(event) {
    if (this.dragging !== event.pointerId) return

    const { name, start, pointer } = this.axis
    const rect = this.split.getBoundingClientRect()
    if (rect[name]) this.resizeTo((event[pointer] - rect[start]) / rect[name])
  }

  endDrag(event) {
    if (this.dragging !== event.pointerId) return
    this.dragging = null
    this.resizer.releasePointerCapture?.(event.pointerId)
    this.split.classList.remove(RESIZING_CLASS)
    this.store()
  }

  keydown(event) {
    const { grow, shrink } = this.axis
    const step = event.shiftKey ? KEY_STEP_LARGE : KEY_STEP
    const current = this.currentShare
    const delta = { [grow]: step, [shrink]: -step, Home: MIN_SHARE - current, End: MAX_SHARE - current }[event.key]
    if (delta === undefined) return

    event.preventDefault()
    // Arrow keys mean other things to the chat around the divider.
    event.stopPropagation()
    this.resizeTo(current + delta)
    this.store()
  }
}
