// Touch selections never fire `mouseup`: a long press, or dragging a selection
// handle, only moves the selection. This watches `selectionchange` for them and
// tells subscribers once the selection has settled.
//
// One document listener is shared by every subscriber. `selectionchange` fires
// on each handle movement (and each keystroke), and there is a subscriber per
// chat message, so a listener each would run them all on every event.

// Room to leave under a touch selection for the browser's selection handles,
// which hang below the last selected line and would otherwise sit on a popup.
export const TOUCH_HANDLE_CLEARANCE = 24

// How long the selection must hold still before subscribers hear about it.
export const SETTLE_MS = 300

const subscribers = new Set()
let timer = null
// Mouse selections are reported by `mouseup` already; only the others are ours.
let lastPointerType = 'mouse'

function notePointer(event) {
  lastPointerType = event.pointerType || 'mouse'
}

function notify() {
  timer = null
  const selection = window.getSelection()
  // A cleared selection is not reported: tapping a selection popup can clear
  // the selection before the tap lands, and closing the popup on that would
  // swallow the tap. Popups close on an outside touch instead.
  if (!selection || selection.isCollapsed) return
  Array.from(subscribers).forEach(callback => callback(selection))
}

function handleSelectionChange() {
  if (lastPointerType === 'mouse') return
  clearTimeout(timer)
  timer = setTimeout(notify, SETTLE_MS)
}

function stop() {
  document.removeEventListener('selectionchange', handleSelectionChange)
  document.removeEventListener('pointerdown', notePointer, true)
  clearTimeout(timer)
  timer = null
  lastPointerType = 'mouse'
}

// Calls `callback(selection)` when a touch or pen selection settles on some
// text. Returns the function that stops watching.
export function watchTouchSelection(callback) {
  if (subscribers.size === 0) {
    document.addEventListener('selectionchange', handleSelectionChange)
    document.addEventListener('pointerdown', notePointer, { capture: true, passive: true })
  }
  subscribers.add(callback)

  return () => {
    subscribers.delete(callback)
    if (subscribers.size === 0) stop()
  }
}
