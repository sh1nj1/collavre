import { exitResend, prefillResend } from './resend_prefill'
import { replaceCommentsPreservingLogins } from './inline_login_preservation'
import { resetPaginationState } from './pagination_state'
import { renderMarkdownInContainer } from '../../lib/utils/markdown'
import { captureScrollAnchor, restoreScrollAnchor } from './retry_scroll_anchor'

export function renderInitialComments(controller, html, { firstPage, latestId, requestedHighlightId, retrying }) {
  const anchor = captureRetryAnchor(controller, retrying, firstPage, requestedHighlightId)
  replaceCommentsPreservingLogins(controller.listTarget, html, controller.currentTopicId)
  if (!firstPage) controller.subTopicSource?.adopt(controller.listTarget)
  resetPaginationState(controller)
  renderMarkdownInContainer(controller.listTarget)
  controller.popupController?.updatePosition()

  if (restoreScrollAnchor(controller.listTarget, anchor)) {
    // A retry reloads the latest page, so keep the reader's message in view.
    controller.stickToBottom = false
  } else {
    positionLoadedMessages(controller, firstPage, latestId, requestedHighlightId)
  }

  controller.initialLoadComplete = true
  controller.updateFirstMessageButton()
  if (controller.formController?.shouldAutoFocusOnOpen()) {
    controller.formController.focusTextarea()
  }
  if (!retrying && controller.formController?.resendSource) exitResend(controller.formController, true)
  controller.element.dispatchEvent(new CustomEvent('comments--list:loaded', { bubbles: true }))
  if (!retrying && !firstPage && !requestedHighlightId) prefillResend(controller)
  controller.reportRenderedAllTopics()
  controller.markCommentsRead()
}

function captureRetryAnchor(controller, retrying, firstPage, requestedHighlightId) {
  const preserve = retrying && !firstPage && !requestedHighlightId &&
    controller.listTarget.querySelector('.comment-item') && !controller.isNearBottom()
  return preserve ? captureScrollAnchor(controller.listTarget) : null
}

function positionLoadedMessages(controller, firstPage, latestId, requestedHighlightId) {
  if (firstPage) {
    controller.allOlderLoaded = true
    controller.allNewerLoaded = controller.getMaxId() === latestId
    controller.listTarget.scrollTop = 0
    controller.showFirstMessage()
  } else if (requestedHighlightId) {
    // We are deep linking
    controller.allNewerLoaded = false // We are likely in middle
    controller.highlightComment(requestedHighlightId)
    controller.highlightAfterLoad = null
    controller.highlightCreativeId = null
  } else {
    // Standard load -> Scroll to bottom (latest)
    controller.scrollToBottom()
    controller.allNewerLoaded = true
  }
}
