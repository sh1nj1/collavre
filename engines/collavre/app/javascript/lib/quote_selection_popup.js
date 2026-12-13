import CommonPopup from './common_popup'
import { TOUCH_HANDLE_CLEARANCE, watchTouchSelection } from './touch_selection_watch'

// The "Review / Ask" popup shown under a text selection, shared by chat
// messages and document mode so both offer the same two actions (plus one
// that moves the discussion to its own topic, see EXTRA_ACTIONS).
//   review   — revise the selected part (message version-up / creative draft)
//   question — ask about it without changing anything

function escapeHtml(text) {
  const div = document.createElement('div')
  div.textContent = text ?? ''
  // innerHTML leaves quotes alone; they must not end the title attribute.
  return div.innerHTML.replace(/"/g, '&quot;')
}

// Labels come from data attributes on the comments popup (i18n), with English
// fallbacks for pages that render without it.
// `extra` adds one more action after the usual two:
//   sub_topic — discuss the selection in a sub-topic of the message's topic
//   new_topic — document mode: start a new topic about the selection
const EXTRA_ACTIONS = {
  sub_topic: dataset => ({ label: dataset.subTopicButtonText || 'Sub-topic', hint: dataset.subTopicButtonHint || '' }),
  new_topic: dataset => ({ label: dataset.newTopicButtonText || 'New topic', hint: dataset.newTopicButtonHint || '' }),
}

export function quoteActionItems(dataset = {}, { extra = null } = {}) {
  const items = [
    { type: 'review', label: dataset.reviewButtonText || 'Review', hint: dataset.reviewButtonHint || '' },
    { type: 'question', label: dataset.askButtonText || 'Ask', hint: dataset.askButtonHint || '' },
  ]
  if (EXTRA_ACTIONS[extra]) items.push({ type: extra, ...EXTRA_ACTIONS[extra](dataset) })
  return items
}

// A chat message's actions. A sub-topic can start from a message in the chat
// popup, unless the message is itself inside a sub-topic (one level only).
export function messageQuoteActionItems(commentEl, commentsPopup) {
  const extra = commentsPopup && commentEl.dataset.subTopicStartable === 'true' ? 'sub_topic' : null
  return quoteActionItems(commentsPopup?.dataset, { extra })
}

// Handles a chat message's "Sub-topic" pick through the topic strip; false
// for any other action, which the caller turns into a quote in the composer.
export function startPickedSubTopic(commentController, type, text, ranges) {
  if (type !== 'sub_topic') return false

  const { element, application } = commentController
  const popup = element.closest('#comments-popup')
  const topics = popup && application.getControllerForElementAndIdentifier(popup, 'comments--topics')
  topics?.startSubTopic(element.dataset.commentId, text, { ranges })
  return true
}

// Offers a chat message's quote popup for the selections made in it, however
// they were made. Returns the function that stops watching.
export function watchMessageSelection(commentController) {
  // A mouse selection is final a frame after mouseup; one made elsewhere
  // closes this message's popup.
  const handleMouseUp = () => requestAnimationFrame(() => {
    commentController.hideReviewPopup()
    commentController.offerReviewPopup()
  })
  document.addEventListener('mouseup', handleMouseUp)
  // Touch selections (long press, selection handles) fire no mouseup. They
  // never close the popup: see `offerReviewPopup`.
  const unwatchTouch = watchTouchSelection(() => {
    commentController.offerReviewPopup({ offset: TOUCH_HANDLE_CLEARANCE })
  })

  return () => {
    document.removeEventListener('mouseup', handleMouseUp)
    unwatchTouch()
  }
}

export default class QuoteSelectionPopup {
  constructor({ container = document.body, onPick }) {
    const el = document.createElement('div')
    el.className = 'common-popup comment-review-popup quote-selection-popup'
    el.style.display = 'none'
    el.style.padding = '0.3em'
    const list = document.createElement('ul')
    list.style.listStyle = 'none'
    list.style.margin = '0'
    list.style.padding = '0'
    el.appendChild(list)
    container.appendChild(el)

    this.element = el
    this.popup = new CommonPopup(el, {
      onSelect: (item) => onPick(item.type),
      renderItem: (item) => `<span title="${escapeHtml(item.hint)}">${escapeHtml(item.label)}</span>`,
    })
  }

  // Positioned below the selection end from a derived rect rather than a live
  // anchor provider: picking an action clears the selection, so there would be
  // nothing left to re-measure. `offset` pushes it further down, clear of the
  // selection handles a touch selection hangs below its last line.
  show(anchorRect, items, { offset = 0 } = {}) {
    const top = anchorRect.bottom + offset
    const belowRect = {
      left: anchorRect.left,
      right: anchorRect.right,
      top,
      bottom: top + 4,
      width: anchorRect.width,
    }
    this.popup.setItems(items)
    this.popup.showAt(belowRect)
  }

  hide() {
    this.popup.hide()
  }

  destroy() {
    this.hide()
    this.element.remove()
  }
}
