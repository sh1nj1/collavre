// Only the title bar of a message toggles its selection: the body is read,
// clicked and text-selected too often to double as a selection target.
export function toggleSelectionFromMessage(event, target) {
  const titleBar = target.closest('.comment-byline')
  if (!titleBar || event.defaultPrevented) return
  if (target.closest('a, button, input, label, select, textarea, summary, img, audio, video, [contenteditable], [role="button"], [role="link"], [role="menu"]')) return

  const selection = window.getSelection()
  if (selection && !selection.isCollapsed) return

  titleBar.closest('.comment-item')?.querySelector('.comment-select-checkbox')?.click()
}

export function setMessageSelection(checkbox, selection) {
  // The server renders a reference without a checkbox; a live update of the
  // message brings one back, so it is dropped the moment it is used.
  if (isTopicReference(checkbox)) return checkbox.remove()

  if (checkbox.checked) {
    selection.add(checkbox.value)
  } else {
    selection.delete(checkbox.value)
  }

  const item = checkbox.closest('.comment-item')
  if (!item) return

  item.classList.toggle('selected-for-move', checkbox.checked)
  if (checkbox.checked) {
    item.draggable = true
  } else {
    item.removeAttribute('draggable')
  }
}

// A message shown by reference in a sub-topic's chat belongs to another topic,
// so the chat's bulk actions (branch, move, merge, delete) cannot include it.
function isTopicReference(checkbox) {
  const openTopicId = checkbox.closest('#comments-list')?.dataset.currentTopicId
  const topicId = checkbox.closest('.comment-item')?.dataset.topicId
  return Boolean(openTopicId && topicId && topicId !== openTopicId)
}
