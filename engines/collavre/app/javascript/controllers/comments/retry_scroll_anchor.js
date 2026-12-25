// Keeps the reader on the same message when the list is reloaded in place. The
// reload returns a fresh page, so a raw pixel offset would point at unrelated
// messages; instead remember the first visible message and its offset.
const MESSAGES = '.comment-item[data-comment-id]:not(.sub-topic-reference)'

export function captureScrollAnchor(list) {
  const listTop = list.getBoundingClientRect().top
  const anchor = Array.from(list.querySelectorAll(MESSAGES))
    .find((item) => item.getBoundingClientRect().bottom > listTop)
  if (!anchor) return null
  return { id: anchor.dataset.commentId, offset: anchor.getBoundingClientRect().top - listTop }
}

// Null when the reader is following the latest message, so the reload may too.
export function captureReadingPosition(controller) {
  if (controller.allNewerLoaded !== false && controller.isNearBottom()) return null
  return captureScrollAnchor(controller.listTarget)
}

// A message deleted meanwhile is replaced by the one after it. Returns false
// when neither is part of the reloaded page so the caller can fall back to the
// default positioning.
export function restoreScrollAnchor(list, anchor) {
  if (!anchor) return false
  const target = Array.from(list.querySelectorAll(MESSAGES))
    .find((item) => Number(item.dataset.commentId) >= Number(anchor.id))
  if (!target) return false
  const offset = target.getBoundingClientRect().top - list.getBoundingClientRect().top
  list.scrollTop += offset - anchor.offset
  return true
}
