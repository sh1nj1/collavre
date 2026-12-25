// Keeps the reader on the same message when the list is reloaded in place. The
// reload returns a fresh page, so a raw pixel offset would point at unrelated
// messages; instead remember the first visible message and its offset.
const MESSAGES = '.comment-item[data-comment-id]:not(.sub-topic-reference)'

function captureScrollAnchor(list) {
  const listTop = list.getBoundingClientRect().top
  const anchor = Array.from(list.querySelectorAll(MESSAGES))
    .find((item) => item.getBoundingClientRect().bottom > listTop)
  if (!anchor) return null
  return { id: anchor.dataset.commentId, offset: anchor.getBoundingClientRect().top - listTop }
}

// Null when the reload has its own target, or when the reader is following the
// latest message and the reload may too.
export function captureReadingPosition(controller, { firstPage, requestedHighlightId }) {
  if (firstPage || requestedHighlightId) return null
  if (controller.allNewerLoaded !== false && controller.isNearBottom()) return null
  return captureScrollAnchor(controller.listTarget)
}

// The reader may have scrolled while the request was in flight, so the current
// position wins over the requested one.
export function restoreReadingPosition(controller, position) {
  if (!position) return () => false
  const anchor = captureScrollAnchor(controller.listTarget) || position
  return () => {
    if (!restoreScrollAnchor(controller.listTarget, anchor)) return false
    controller.stickToBottom = false
    controller.allNewerLoaded = !controller.loadedPageHasNewer
    return true
  }
}

// True when the reader scrolled out of the requested page while it was loading.
// Rendering it would move them, so the caller reloads around where they are now.
export function readerLeftPage(controller, html, position) {
  const anchor = position && captureScrollAnchor(controller.listTarget)
  if (!anchor || anchor.id === position.id) return false
  const page = new DOMParser().parseFromString(html, 'text/html')
  const ids = Array.from(page.querySelectorAll(MESSAGES), (item) => Number(item.dataset.commentId))
  if (ids.length === 0) return false
  const id = Number(anchor.id)
  return id < ids[0] || (id > ids[ids.length - 1] && controller.loadedPageHasNewer)
}

// A message deleted meanwhile is replaced by the one after it. Returns false
// when neither is part of the reloaded page so the caller can fall back to the
// default positioning.
function restoreScrollAnchor(list, anchor) {
  if (!anchor) return false
  const target = Array.from(list.querySelectorAll(MESSAGES))
    .find((item) => Number(item.dataset.commentId) >= Number(anchor.id))
  if (!target) return false
  const offset = target.getBoundingClientRect().top - list.getBoundingClientRect().top
  list.scrollTop += offset - anchor.offset
  return true
}
