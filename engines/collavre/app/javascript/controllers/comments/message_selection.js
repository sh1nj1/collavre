import { TRIGGER_SELECTOR } from '../../lib/quote_trigger'

export function toggleSelectionFromMessage(event, target) {
  const content = target.closest('.comment-content')
  if (!content || event.defaultPrevented || target.closest(TRIGGER_SELECTOR)) return
  if (target.closest('a, button, input, label, select, textarea, summary, img, audio, video, [contenteditable], [role="button"], [role="link"]')) return

  const selection = window.getSelection()
  if (selection && !selection.isCollapsed) return

  content.closest('.comment-item')?.querySelector('.comment-select-checkbox')?.click()
}

export function checkboxesInTextSelection(list, selection) {
  if (!selection?.rangeCount || selection.isCollapsed) return []
  if (!selection.toString().trim()) return []

  const range = selection.getRangeAt(0)
  return Array.from(list.querySelectorAll('.comment-select-checkbox')).filter((checkbox) => {
    const content = checkbox.closest('.comment-item')?.querySelector('.comment-content')
    return !checkbox.checked && content && range.intersectsNode(content) && !isTopicReference(checkbox)
  })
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

// A plain left-button press on message text may start a text selection.
export function startsTextSelection(list, event) {
  return event.button === 0 && event.detail <= 1 &&
    event.target instanceof Element &&
    list.contains(event.target) &&
    !event.target.closest('[contenteditable]')
}

// A text selection that ran across messages selects those messages.
export function finishTextSelection(controller, event) {
  if (event.button !== 0 || !controller.textSelectionStarted) return
  controller.textSelectionStarted = false

  const checkboxes = checkboxesInTextSelection(controller.listTarget, window.getSelection())
  if (checkboxes.length) controller.selectCheckboxes(checkboxes)
}
