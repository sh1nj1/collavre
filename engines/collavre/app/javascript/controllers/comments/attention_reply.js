import { alertDialog } from '../../lib/utils/dialog'
import { setSubmitMode } from './submit_button_mode'

// Answering a "Needs attention" row borrows the chat composer: the row names
// the notification to answer, and the reply is posted the way the inbox System
// topic posts one (InboxReplyService), whichever topic is selected underneath.
// `form` is the comments--form controller.

// Replies are public and the searchable topic is covered. Keep the shared
// toolbar in place while those two controls are unavailable.
function setTopicControlsDisabled(form, disabled) {
  form.privateCheckboxTarget.disabled = disabled
  form.searchButtonTarget.disabled = disabled
}

function canBorrowComposer(form) {
  if (!form || form.sending || !form.canComment) return false
  // Neither edits nor quoted feedback can be saved as topic drafts.
  if (form.editingId) {
    alertDialog(form._getI18nText('inboxUnfinishedEdit',
      'Save or cancel your changes in the chat before replying.'))
    return false
  }
  if (!form._reviewStore.holdsReview) return true

  alertDialog(form._getI18nText('inboxUnfinishedReview',
    'Send or cancel your quoted message in the chat before replying.'))
  return false
}

// target: { alarmId, topicId, label, placeholder }. Refused while a send is in
// flight, because that send resets the composer when it settles.
export function beginAttentionReply(form, target) {
  if (!canBorrowComposer(form)) return false

  if (form._attentionReply?.alarmId === String(target.alarmId)) {
    form.focusTextarea({ explicit: true })
    return true
  }

  const topicDraft = form._attentionReply?.topicDraft ?? {
    key: form._drafts._activeDraftKey,
    files: form.currentImageFiles(),
    isPrivate: form.hasPrivateCheckboxTarget && form.privateCheckboxTarget.checked,
  }
  // Switching rows stays inside the borrowed composer. Ending the previous
  // reply via resetForm would restore the topic draft into the next answer.
  if (form._attentionReply) form._attentionReply = null
  else form._flushDraftSave()
  form.resetForm()
  form._attentionReply = { topicDraft, alarmId: String(target.alarmId), topicId: String(target.topicId) }
  setTopicControlsDisabled(form, true)
  // The answer now goes to the row, not to the System message shown as target.
  form.markInboxReplyTarget()
  form.textareaTarget.placeholder = target.placeholder || ''
  form.quoteIndicatorTextTarget.textContent = target.label || ''
  form.quoteIndicatorTarget.style.display = ''
  if (form.hasQuoteCancelButtonTarget) form.quoteCancelButtonTarget.style.display = ''
  setSubmitMode(form.submitTarget, 'inbox-reply', form._getI18nText('inboxReplyButton', 'Reply'))
  form.updateFormVisibility()
  form.focusTextarea({ explicit: true })
  return true
}

// Hands the composer back to the selected topic, with that topic's own draft.
// `sent` tells the pane whether the reply went out.
export function endAttentionReply(form, { afterSubmission = false } = {}) {
  if (!form?._attentionReply) return

  const { topicDraft, sent } = form._attentionReply
  form._attentionReply = null
  setTopicControlsDisabled(form, false)
  form.quoteIndicatorTarget.style.display = 'none'
  form.quoteIndicatorTextTarget.textContent = ''
  form.clearImageAttachments()
  form.textareaTarget.value = ''
  form.textareaTarget.placeholder = form._defaultPlaceholder()
  form.textareaTarget.style.height = 'auto'
  setSubmitMode(form.submitTarget, null)
  form.updateFormVisibility()
  form._updateInboxReplyMode()
  if (topicDraft.key && topicDraft.key === form._drafts._activeDraftKey && form.canComment) {
    if (topicDraft.files.length) {
      form.setImageFiles(topicDraft.files)
      form.updateAttachmentList()
    }
    if (topicDraft.isPrivate) {
      form.privateCheckboxTarget.checked = true
      form.privateCheckboxTarget.dispatchEvent(new Event('change'))
    }
  }
  form._restoreDraft()
  form.element.dispatchEvent(new CustomEvent('comments--form:attention-reply-ended', {
    detail: { sent: Boolean(afterSubmission || sent) },
  }))
}

// True while the textarea holds something other than the selected topic's
// draft: review quotes, or an answer to a Needs attention row.
export function borrowsComposer(form) {
  return form._reviewStore.holdsReview || Boolean(form._attentionReply)
}

// A late response belongs to the session that started the request. The hidden
// topic should never scroll, leave history mode or advance its read pointer.
export function settleAttentionReply(form, reply, html, submittedText) {
  if (form._attentionReply !== reply) return
  // Keep the target for a follow-up, but refresh the settled row even on later cancellation.
  reply.sent = true
  if (form.textareaTarget.value === submittedText) form.resetForm({ afterSubmission: true })
  const list = form.listController
  if (reply.topicId === String(form.currentTopicId) && list?.allNewerLoaded && !list.manualSearchQuery) {
    form.renderCommentHtml(html, { replaceExisting: false })
  }
}
