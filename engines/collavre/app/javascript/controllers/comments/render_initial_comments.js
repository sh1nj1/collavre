import { exitResend, prefillResend } from './resend_prefill'
import { replaceCommentsPreservingLogins } from './inline_login_preservation'
import { resetPaginationState } from './pagination_state'
import { renderMarkdownInContainer } from '../../lib/utils/markdown'
import { restoreReadingPosition } from './retry_scroll_anchor'

export function renderInitialComments(controller, html, { firstPage, latestId, requestedHighlightId, retrying, position }) {
  const restorePosition = restoreReadingPosition(controller, position)
  replaceCommentsPreservingLogins(controller.listTarget, html, controller.currentTopicId)
  if (!firstPage) controller.subTopicSource?.adopt(controller.listTarget)
  resetPaginationState(controller)
  renderMarkdownInContainer(controller.listTarget)
  controller.popupController?.updatePosition()

  if (!restorePosition()) positionLoadedMessages(controller, firstPage, latestId, requestedHighlightId)

  controller.initialLoadComplete = true
  controller.updateFirstMessageButton()
  if (controller.formController?.shouldAutoFocusOnOpen()) {
    controller.formController.focusTextarea()
  }
  if (!retrying && controller.formController?.resendSource) exitResend(controller.formController, true)
  controller.element.dispatchEvent(new CustomEvent('comments--list:loaded', { bubbles: true }))
  // Only the latest page shows whether the reader's message is still the last one.
  if (!retrying && !firstPage && controller.allNewerLoaded) prefillResend(controller)
  controller.reportRenderedAllTopics()
  controller.markCommentsRead()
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
