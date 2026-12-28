import { alertDialog, confirmDialog } from '../../lib/utils/dialog'
import csrfFetch, { refreshCsrfToken } from '../../lib/api/csrf_fetch'

function parseCommentResponse(response) {
  if (response.ok) return response.text()
  return response.json().then((json) => {
    throw new Error(json.errors?.join(', ') || 'Unable to save comment')
  })
}

export function fetchCommentRequest(url, { method, body }) {
  return csrfFetch(url, { method, body, updateToken: false })
}

export function appendCommentDestination(formData, controller, editingId) {
  // An edit in the notices pane must never move the message to the underlying chat.
  if (editingId && controller.editingNotice) return
  // A reply written from the Needs attention pane names its own notification.
  const reply = editingId ? null : controller._attentionReply
  if (reply) {
    formData.append('comment[topic_id]', reply.topicId)
    formData.append('inbox_alarm_id', reply.alarmId)
    return reply
  }

  const topicId = controller.currentTopicId || controller._mainTopicId
  if (topicId) formData.append('comment[topic_id]', topicId)
  if (controller._isInboxSystemTopic && !editingId) {
    formData.append('inbox_alarm_id', controller._inboxAlarmId || '')
    // Tells the server the user chose this message, so a reply that cannot reach
    // its chat is refused rather than kept in the inbox as if it were delivered.
    if (controller._inboxReplyPin) formData.append('inbox_alarm_picked', '1')
  }
}

// A failed inbox reply keeps the notification it was written for. Only when that
// notification is gone, or none was shown, does the form pick the latest one, so
// the indicator names the new target before the user sends again.
function refreshInboxReplyTarget(controller) {
  if (!controller._isInboxSystemTopic || controller._attentionReply) return
  const id = controller._inboxAlarmId
  if (id && document.getElementById(`comment_${id}`)) return
  controller._inboxReplyPin = null
  controller._updateInboxReplyMode()
}

class FeedbackCancelled extends Error {}

export async function showSubmissionError(controller, error, fallback) {
  if (error instanceof FeedbackCancelled) controller.focusTextarea({ explicit: true })
  else await Promise.allSettled([ alertDialog(error?.message || fallback) ])
  return true
}

export function buildCommentRequest(creativeId, body, editingId) {
  const collectionUrl = `/creatives/${creativeId}/comments`
  const url = editingId ? `${collectionUrl}/${editingId}` : collectionUrl
  const method = editingId ? 'PATCH' : 'POST'
  const send = () => fetchCommentRequest(url, { method, body })
  if (editingId || !body.get('comment[content]')?.includes('@')) return send

  body.set('check_feedback', '1')
  return async () => {
    const response = await send()
    if (response.status !== 428 || body.has('confirmed_feedback_ids')) return response

    const { message, feedback_ids } = await response.json()
    if (!await confirmDialog(message)) throw new FeedbackCancelled()
    body.set('confirmed_feedback_ids', feedback_ids)
    return send()
  }
}

// The controller owns the existing retry flag and resets it when its UI settles.
// Keep refresh effects limited to HEAD; comment responses do not rotate the token.
// A 409 is a refused inbox reply (InboxReplyService::DeliveryError).
export function parseCommentRequestResponse(response, retry, retryState) {
  if (response.status === 422 && !response.ok && !retryState._hasRetried) {
    retryState._hasRetried = true
    return refreshCsrfToken().then(retry).then(parseCommentResponse)
  }
  if (response.status === 409) refreshInboxReplyTarget(retryState)
  return parseCommentResponse(response)
}
