import { setSubmitMode } from './submit_button_mode'

// Answering a "Needs attention" row borrows the chat composer: the row names
// the notification to answer, and the reply is posted the way the inbox System
// topic posts one (InboxReplyService), whichever topic is selected underneath.
// `form` is the comments--form controller.

// target: { alarmId, topicId, label, placeholder }. Refused while a send is in
// flight, because that send resets the composer when it settles.
export function beginAttentionReply(form, target) {
  if (!form || form.sending || !form.canComment) return false

  form._flushDraftSave()
  form.resetForm()
  form._attentionReply = { alarmId: String(target.alarmId), topicId: String(target.topicId) }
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

  form._attentionReply = null
  form.quoteIndicatorTarget.style.display = 'none'
  form.quoteIndicatorTextTarget.textContent = ''
  form.clearImageAttachments()
  form.textareaTarget.value = ''
  form.textareaTarget.placeholder = form._defaultPlaceholder()
  form.textareaTarget.style.height = 'auto'
  setSubmitMode(form.submitTarget, null)
  form.updateFormVisibility()
  form._updateInboxReplyMode()
  form._restoreDraft()
  form.element.dispatchEvent(new CustomEvent('comments--form:attention-reply-ended', {
    detail: { sent: Boolean(afterSubmission) },
  }))
}

// True while the textarea holds something other than the selected topic's
// draft: review quotes, or an answer to a Needs attention row.
export function borrowsComposer(form) {
  return form._reviewStore.holdsReview || Boolean(form._attentionReply)
}
