import { clearTopicStrip, openAllItems } from './creative_chat_navigation'
import { setCreativeTitle } from "collavre/lib/creative_title"
import { clearChatActiveRow, markChatActiveRow, observeCreativeProgress } from './popup_creative_progress'
import chatHistory from '../../lib/chat_history'

export function reloadDockedHighlight(owner, creativeId, highlightId) {
  owner.openGeneration += 1
  const listController = owner.listController
  // This direct reload supersedes any full open that is still waiting for
  // topics. That open will stop at its generation check, so release the
  // suppression it installed before starting the replacement highlight load.
  if (listController) listController.suppressTopicChangeLoad = false
  const existingComment = document.getElementById(`comment_${highlightId}`)
  if (existingComment && listController?.listTarget?.contains(existingComment)) {
    listController.highlightComment(highlightId)
    return
  }

  listController?.onPopupOpened({
    creativeId,
    highlightId,
    topicId: owner.topicsController?.currentTopicId,
  })
}

export function resetDockedToEmpty(owner) {
  owner.openGeneration += 1

  if (owner.isFullscreen()) owner._exitFullscreenState()

  if (owner.dockedOpenTimeout) {
    window.clearTimeout(owner.dockedOpenTimeout)
    owner.dockedOpenTimeout = null
  }

  if (openAllItems(owner)) return
  owner.currentButton = null
  owner.element.dataset.creativeId = ''
  owner.element.dataset.canComment = 'false'
  owner.element.dataset.creativeSnippet = ''
  setCreativeTitle(owner.titleTarget, owner.element.dataset.defaultTitle || '', '')
  observeCreativeProgress(owner)
  clearChatActiveRow()
  owner._hideNavDropdown()

  if (owner.listController) owner.listController.creativeId = null
  owner.closeChildControllers()
  owner.formController?.setCommentPermission(false)
  clearTopicStrip(owner.element)
  if (owner.hasListTarget) {
    owner.listTarget.classList.add('docked-empty')
    owner.listTarget.textContent = owner.element.dataset.dockedEmptyText || ''
  }
  owner.showPopup()
  owner.dispatchPopupClosed()
}

export function handleCreativeDestroyed(owner, event) {
  const destroyedIds = event.detail?.creativeIds || []

  // Remove destroyed creatives from navigation history
  destroyedIds.forEach(id => chatHistory.remove(id))
  owner._updateNavButtons()

  if (owner.element.style.display !== 'flex') return
  if (destroyedIds.includes(owner.element.dataset.creativeId)) {
    if (owner.isDocked() && !owner.isFullscreen()) {
      owner.resetDockedToEmpty()
    } else {
      owner.close()
    }
  }
}

export function handleEditingStart(owner) {
  if (owner.element.style.display === 'flex' && !owner.isFullscreen()) {
    owner.element.classList.add('editor-behind')
  }
}

function chatTrigger(owner, button, allItems) {
  return {
    canComment: allItems || button.dataset.canComment === 'true',
    label: allItems ? owner.element.dataset.allItemsTitle : button.dataset.creativeSnippet,
    autoFocus: button ? button.dataset.autoFocusOnOpen || 'true' : 'false',
  }
}

export async function open(owner, button, { creativeId, highlightId, topicId, allItems = false } = {}) {
  const openGeneration = ++owner.openGeneration
  if (owner.hasListTarget) owner.listTarget.classList.remove('docked-empty')
  owner.currentButton = button
  const resolvedCreativeId = creativeId || button?.dataset.creativeId
  const { canComment, label, autoFocus } = chatTrigger(owner, button, allItems)
  owner.element.toggleAttribute('data-all-items', allItems)
  const snippet = setCreativeTitle(owner.titleTarget, label || '', resolvedCreativeId)

  owner.element.dataset.creativeId = resolvedCreativeId || ''
  owner.element.dataset.canComment = canComment ? 'true' : 'false'
  owner.element.dataset.autoFocusOnOpen = autoFocus

  markChatActiveRow(owner, resolvedCreativeId)

  owner.prepareSize()

  owner.showPopup()
  owner.updatePosition()

  const opened = await owner.notifyChildControllers({ creativeId: resolvedCreativeId, canComment, highlightId, topicId, openGeneration })
  if (!opened) return

  // Track in chat navigation history (skip if navigating via back/forward)
  if (!owner._isNavigating) {
    chatHistory.push({ creativeId: resolvedCreativeId, snippet, canComment, allItems })
  }
  owner._updateNavButtons()

  owner.dispatchPopupOpened(resolvedCreativeId, highlightId || topicId)
}

export async function openForCreative(owner, { highlightId, trackHistory = true } = {}) {
  const openGeneration = ++owner.openGeneration
  if (owner.hasListTarget) owner.listTarget.classList.remove('docked-empty')
  owner.element.removeAttribute('data-all-items')
  const resolvedCreativeId = owner.element.dataset.creativeId
  const canComment = owner.element.dataset.canComment === 'true'
  const snippet = setCreativeTitle(owner.titleTarget, owner.element.dataset.creativeSnippet || '', resolvedCreativeId)

  owner.currentButton = null
  owner.element.dataset.creativeId = resolvedCreativeId || ''
  owner.element.dataset.canComment = canComment ? 'true' : 'false'
  owner.element.dataset.autoFocusOnOpen = 'true'

  markChatActiveRow(owner, resolvedCreativeId)

  owner.showPopup({ trackHistory })

  const opened = await owner.notifyChildControllers({
    creativeId: resolvedCreativeId,
    canComment,
    highlightId,
    openGeneration,
  })
  if (!opened) return

  // Track in chat navigation history
  if (!owner._isNavigating) {
    chatHistory.push({ creativeId: resolvedCreativeId, snippet, canComment })
  }
  owner._updateNavButtons()

  owner.dispatchPopupOpened(resolvedCreativeId, highlightId)
}

export function dispatchPopupOpened(owner, creativeId, linkTarget) {
  owner.element.dispatchEvent(new CustomEvent('comments-popup:opened', {
    bubbles: true,
    detail: {
      creativeId,
      restoreSelection: !linkTarget && !owner.topicsController?.hasDeepLinkSelection,
      badgeContainer: owner.element.querySelector('[data-integration-badges]')
    }
  }))
}
