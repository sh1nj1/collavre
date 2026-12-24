import { exitResend } from './resend_prefill'
import { applyQuoteTarget } from '../../lib/creative_quote'
import { setSubmitMode } from './submit_button_mode'
import { endAttentionReply } from './attention_reply'
import { unpinInboxReplyTarget } from './inbox_reply_target'
import { installReviewQuoteSuspension } from './review_quote_suspension'

// review_type (and a document-mode quote target) staged by handleSend.
export function _appendPendingReview(owner, formData) {
  if (!owner._pendingReviewType) return
  formData.append('comment[review_type]', owner._pendingReviewType)
  if (owner._pendingCreativeQuote) applyQuoteTarget(formData, owner._pendingCreativeQuote)
  owner._pendingReviewType = null
  owner._pendingCreativeQuote = null
}

// Append a review quote as a visual chip above the textarea.
// options: { type, creativeId, label } — creativeId marks a document-mode quote.
export function appendReviewQuote(owner, commentId, selectedText, options = {}) {
  if (!selectedText) return

  const store = owner._reviewStore
  if (store.isEmpty) owner._flushDraftSave()
  exitResend(owner, true)
  store.saveTextarea(owner.textareaTarget.value)

  if (commentId && !options.creativeId) owner.quotedCommentIdTarget.value = commentId

  store.add(commentId, selectedText, options)
  owner._renderReviewQuoteChips()
  owner._updateSubmitButton()

  owner.textareaTarget.value = ''
  owner.textareaTarget.placeholder = owner._getI18nText('reviewFeedbackPlaceholder', 'Write feedback for this quote...')
  owner.focusTextarea({ explicit: true })
}

// A question whose send failed goes back to the composer with its text.
export function returnFailedQuestion(owner, quote) {
  const store = owner._reviewStore
  if (owner.editingId) {
    // A message edit began meanwhile and has the textarea: wait for its end.
    installReviewQuoteSuspension(owner)
    store.putAside(quote)
    owner._renderReviewQuoteChips()
    return
  }
  if (store.isEmpty) owner._flushDraftSave()
  store.saveTextarea(owner.textareaTarget.value)
  store.putBack(quote)
  if (quote.commentId) owner.quotedCommentIdTarget.value = quote.commentId
  if (store.activeId === quote.id) {
    owner.textareaTarget.value = quote.feedback
    owner.textareaTarget.placeholder = owner._getI18nText('reviewFeedbackPlaceholder', 'Write feedback for this quote...')
  }
  owner._renderReviewQuoteChips()
  owner._updateSubmitButton()
}

export function _commitActiveQuote(owner) {
  const store = owner._reviewStore
  store.commitActive(owner.textareaTarget.value)
  owner.textareaTarget.value = store.summary
  owner.textareaTarget.placeholder = owner._getI18nText('reviewSummaryPlaceholder', 'Overall comment (optional)...')
  owner._renderReviewQuoteChips()
  owner._updateSubmitButton()
  owner.focusTextarea({ explicit: true })
}

export function _updateSubmitButton(owner) {
  const state = owner._reviewStore.buttonState
  if (state === 'normal') {
    setSubmitMode(owner.submitTarget, null)
    return
  }

  const labels = {
    'add': owner._getI18nText('reviewAddQuote', '+ Add'),
    'send-review': owner._getI18nText('reviewSend', 'Send review'),
    'send-question': owner._getI18nText('reviewSendQuestion', 'Send question'),
  }
  setSubmitMode(owner.submitTarget, state, labels[state])
}

export function _restoreOrdinaryDraft(owner) {
  owner.quotedCommentIdTarget.value = ''
  owner.quotedTextTarget.value = ''
  owner.textareaTarget.value = ''
  owner.textareaTarget.placeholder = owner._defaultPlaceholder()
  owner._restoreDraft()
}

export function _getI18nText(owner, key, fallback) {
  return owner.element.dataset[key] || fallback
}

export function _defaultPlaceholder(owner) {
  return owner._getI18nText('chatInputHint', 'Type a message · @ Mention · $ Prompt · / Command')
}

export function cancelQuote(owner, options) {
  unpinInboxReplyTarget(owner, options)
  owner.quotedCommentIdTarget.value = ''
  owner.quotedTextTarget.value = ''
  owner.quoteIndicatorTarget.style.display = 'none'
  owner.quoteIndicatorTextTarget.textContent = ''
  owner._reviewStore.clear()
  owner._renderReviewQuoteChips()
  owner._updateSubmitButton()
  owner.textareaTarget.placeholder = owner._defaultPlaceholder()
  endAttentionReply(owner, options)
  // Re-apply inbox reply mode indicator if we're in inbox System topic
  if (owner._isInboxSystemTopic) requestAnimationFrame(() => owner._updateInboxReplyMode())
}
