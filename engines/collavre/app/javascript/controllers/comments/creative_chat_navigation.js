import { markChatActiveRow } from './popup_creative_progress'

// Keep workspace synchronization separate from explicit chat-open intent.
export function handleCreativeChatClick(popup, detail) {
  const { button, creativeId, highlightId, topicId, workspaceSync } = detail
  if (!button) return
  if (button.dataset.allItemsChat) {
    popup.expandDocked()
    return openAllItems(popup, button)
  }
  const openRequested = detail.openRequested === true
  const targetId = creativeId || button.dataset.creativeId
  if (workspaceSync && !popup.isDocked() && !openRequested) {
    closePreviousFloatingChat(popup, targetId)
    return
  }
  if (clearUnavailableChat(popup, button, creativeId)) return
  const shouldExpand = !workspaceSync || openRequested
  if (isCurrentChat(popup, targetId)) {
    updateCurrentChat(popup, { button, creativeId, targetId, highlightId, topicId, shouldExpand, openRequested })
    return
  }
  if (shouldExpand) popup.expandDocked({ scrollToBottom: !highlightId })
  openCreativeChat(popup, button, { creativeId, highlightId, topicId })
}

// A home chat and the Inbox menu share a creative, but only the menu
// should restore the last topic or Needs attention.
function isCurrentChat(popup, targetId) {
  const el = popup.element
  return el.style.display === 'flex' && el.dataset.creativeId === targetId && !el.hasAttribute('data-all-items')
}

export function openAllItems(popup, button = null) {
  const data = popup.element.dataset
  const creativeId = popup.element.getAttribute('data-comments--attention-inbox-id-value')
  if (!creativeId || !data.inboxMainId) return false

  return popup.open(button, { creativeId, topicId: data.inboxMainId, allItems: true })
}

function clearUnavailableChat(popup, button, creativeId) {
  const atRoot = !creativeId && button.dataset.workspaceNavigationState === 'true'
  if (!atRoot && button.dataset.canComment !== 'false') return false

  if (popup.isDocked()) popup.resetDockedToEmpty()
  else popup.close()
  return true
}

function closePreviousFloatingChat(popup, targetId) {
  if (popup.element.style.display === 'flex' && popup.element.dataset.creativeId !== String(targetId || '')) {
    popup.close()
  }
}

function updateCurrentChat(popup, { button, creativeId, targetId, highlightId, topicId, shouldExpand, openRequested }) {
  if (topicId) popup.topicsController?.selectTopic(topicId, { userInitiated: true })
  if (popup.isDocked()) {
    if (shouldExpand) popup.expandDocked({ scrollToBottom: !highlightId })
    if (highlightId) popup.reloadDockedHighlight(targetId, highlightId)
    markChatActiveRow(popup, targetId)
    return
  }
  if (openRequested) {
    if (highlightId) popup.open(button, { creativeId, highlightId })
    return
  }
  popup.close()
}

function openCreativeChat(popup, button, { creativeId, highlightId, topicId }) {
  const options = { creativeId }
  if (highlightId) options.highlightId = highlightId
  if (topicId) options.topicId = topicId
  popup.open(button, options)
}

// A fresh open drops the previous session's deep link. An opener that names
// the topic (the PDD kickoff) outranks the saved one the same way a link does.
export function resetOpeningTopic(popup, { creativeId, highlightId, topicId }) {
  const topics = popup.topicsController
  if (topicId) topics?.setOverrideTopicId(topicId)
  else topics?.clearOverrideTopicId()

  const attention = popup.application.getControllerForElementAndIdentifier(popup.element, 'comments--attention')
  attention?.onChatWillOpen({ creativeId, highlightId, topicId })
}

// The virtual inbox chip is server-rendered once and reused across chats.
export function clearTopicStrip(element) {
  const strip = element.querySelector('#comment-topics')
  const attention = strip?.querySelector('.topic-attention')
  if (attention) attention.hidden = true
  strip?.replaceChildren(...(attention ? [attention] : []))
}
