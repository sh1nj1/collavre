import { setSubmitMode } from './submit_button_mode'

export function canResend(comment) {
  const userId = document.body.dataset.currentUserId
  const data = comment?.dataset
  return userId && data?.userId === userId && data.aiUser !== 'true' &&
    data.private !== 'true' && data.inboxSystem !== 'true' && data.commandMessage !== 'true'
}

function latestHuman(list) {
  const messages = list.listTarget.querySelectorAll('.comment-item[data-user-id]:not([data-user-id=""]):not([data-ai-user="true"]):not(.sub-topic-reference)')
  return messages[messages.length - 1]
}

function originalText(comment) {
  return comment.querySelector('.edit-comment-btn')?.dataset.commentContent
}

function ordinaryComposer(form) {
  return form.canComment && !form.readOnlyTopic && !form.editingId && !form.sending &&
    !form._attentionReply && form._reviewStore.isEmpty && !form._reviewStore.isSuspended &&
    !form.privateCheckboxTarget.checked && !form.currentImageFiles().length
}

export function prefillResend(list) {
  const form = list.formController
  if (!form?.canComment || !list.currentTopicId || list.manualSearchQuery) return
  if (!ordinaryComposer(form) || form.textareaTarget.value) return
  const comment = latestHuman(list)
  if (!canResend(comment) || !(Number(comment.dataset.resendCount) >= 2)) return
  if (comment.dataset.topicId !== String(list.currentTopicId)) return
  const content = originalText(comment)
  if (!content?.trim()) return

  form.resendSource = { id: comment.dataset.commentId, topic_id: comment.dataset.topicId, content }
  form.textareaTarget.value = content
  form.textareaTarget.setSelectionRange(0, content.length)
  form._autoResize()
  setSubmitMode(form.submitTarget, 'resend', form.element.dataset.resendLabel)
}

export function sourceMatches(form, source) {
  const comment = latestHuman(form.listController)
  return form.resendSource === source && ordinaryComposer(form) && canResend(comment) &&
    comment.dataset.commentId === source.id && originalText(comment) === source.content &&
    String(form.currentTopicId) === source.topic_id
}

export function exitResend(form, clear = false) {
  if (!form.resendSource) return
  if (clear && form.textareaTarget.value === form.resendSource.content) {
    form.textareaTarget.value = ''
    form._autoResize()
  }
  form.resendSource = null
  setSubmitMode(form.submitTarget, null)
}
