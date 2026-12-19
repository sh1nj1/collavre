// @ts-check
import { applyPendingQuoteSource } from '../../lib/quote_source_highlight'

/**
 * @this {{prevMsgNavigator?: {notifyProgrammaticScroll: () => void}, stickToBottom: boolean}}
 * @param {string | number} commentId
 */
export function highlightComment(commentId) {
  const comment = document.getElementById(`comment_${commentId}`)
  if (!comment) return
  this.prevMsgNavigator?.notifyProgrammaticScroll()
  // A list that was following its latest message would be taken back to the
  // bottom by the content this load just added.
  this.stickToBottom = false
  comment.scrollIntoView({ behavior: 'auto', block: 'center' })
  comment.classList.add('highlight-flash')
  comment.dataset.highlighted = 'true'
  window.setTimeout(() => comment.classList.remove('highlight-flash'), 2000)
  applyPendingQuoteSource(document, window, commentId)
}
