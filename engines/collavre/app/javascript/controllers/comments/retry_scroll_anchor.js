// Keeps the reader on the same message when a failed load is retried. The
// retry returns a fresh page, so a raw pixel offset would point at unrelated
// messages; instead remember the first visible message and its offset.
export function captureScrollAnchor(list) {
  const listTop = list.getBoundingClientRect().top
  const anchor = Array.from(list.querySelectorAll('.comment-item[data-comment-id]'))
    .find((item) => item.getBoundingClientRect().bottom > listTop)
  if (!anchor) return null
  return { id: anchor.dataset.commentId, offset: anchor.getBoundingClientRect().top - listTop }
}

// Returns false when the anchored message is not part of the reloaded page so
// the caller can fall back to the default positioning.
export function restoreScrollAnchor(list, anchor) {
  if (!anchor) return false
  const target = Array.from(list.querySelectorAll('.comment-item[data-comment-id]'))
    .find((item) => item.dataset.commentId === anchor.id)
  if (!target) return false
  const offset = target.getBoundingClientRect().top - list.getBoundingClientRect().top
  list.scrollTop += offset - anchor.offset
  return true
}
