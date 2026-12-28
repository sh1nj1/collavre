import { exitResend } from './resend_prefill'
import { resendFromComposer } from './resend_action'
import { focusWhenAvailable } from '../../lib/utils/focus'
import { setSubmitMode } from './submit_button_mode'

export function setCommentPermission(owner, canComment) {
  owner.canComment = canComment
  owner.updateFormVisibility()

  if (!canComment) {
    owner._flushDraftSave()
    owner._drafts._draftSaveSuspendedForPermission = true
    owner.stopSpeechRecognition()
    owner.resetForm()
    return
  }

  owner._drafts._draftSaveSuspendedForPermission = false
  owner._restoreDraft()
}

export function shouldAutoFocusOnOpen(owner) {
  if (owner.readOnlyTopic) return false
  if (window.innerWidth <= 768) return false
  return owner.element.dataset.autoFocusOnOpen !== 'false'
}

export function updateFormVisibility(owner) {
  const writable = !owner.readOnlyTopic || owner._attentionReply || owner.editingNotice
  owner.formTarget.style.display = owner.canComment && writable ? '' : 'none'
}

export function focusTextarea(owner, options) {
  focusWhenAvailable(owner.textareaTarget, options)
}

export function startEditing(owner, { id, content, private: isPrivate, notice = false }) {
  owner._flushDraftSave()
  exitResend(owner, true)
  owner.editingId = id
  owner.editingNotice = notice
  if (notice) owner.updateFormVisibility()
  owner.textareaTarget.value = content || ''
  if (owner.privateCheckboxTarget) {
    owner.privateCheckboxTarget.checked = !!isPrivate
    owner.privateCheckboxTarget.dispatchEvent(new Event('change'))
  }
  owner.clearImageAttachments()
  setSubmitMode(owner.submitTarget, 'edit', owner.element.dataset.updateCommentText)
  if (owner.cancelTarget) owner.cancelTarget.style.display = ''
  requestAnimationFrame(() => owner._autoResize())
  owner.focusTextarea({ explicit: true })
}

export function resetForm(owner, options) {
  exitResend(owner, true)
  owner.formTarget.reset()
  owner.editingId = null
  if (owner.editingNotice) {
    owner.editingNotice = false
    owner.updateFormVisibility()
  }
  setSubmitMode(owner.submitTarget, null)
  owner.submitTarget.disabled = false
  if (owner.cancelTarget) owner.cancelTarget.style.display = 'none'
  owner.clearImageAttachments()
  owner.cancelQuote(options)
  owner.textareaTarget.placeholder = owner._defaultPlaceholder()
  // Reset textarea height after clearing content
  owner.textareaTarget.style.height = 'auto'
}

export function setSendingState(owner, isSending) {
  if (!owner.submitTarget) return

  if (isSending) {
    owner.submitTarget.disabled = true
    return
  }

  owner.submitTarget.disabled = false
  owner.sending = false
}

export function handleSpecialSend(owner, store) {
  if (owner.resendSource) {
    if (owner.textareaTarget.value === owner.resendSource.content) {
      resendFromComposer(owner)
      return true
    }
    exitResend(owner)
  }
  if (!store.hasActive || store.isEmpty) return false
  if (store.activeQuote?.type === 'question') {
    store.saveActiveFeedback(owner.textareaTarget.value)
    owner._sendQuestionQuote(store.activeQuote)
  } else {
    owner._commitActiveQuote()
  }
  return true
}
