import { refreshCsrfToken } from '../../lib/api/csrf_fetch'

function parseCommentResponse(response) {
  if (response.ok) return response.text()
  return response.json().then((json) => {
    throw new Error(json.errors?.join(', ') || 'Unable to save comment')
  })
}

export function fetchCommentRequest(url, { method, body }) {
  return fetch(url, {
    method,
    headers: { 'X-CSRF-Token': document.querySelector('meta[name=csrf-token]').content },
    body,
  })
}

export function appendCommentDestination(formData, controller, editingId) {
  // A reply written from the Needs attention pane names its own notification.
  const reply = editingId ? null : controller._attentionReply
  controller._attentionReplyInFlight = reply
  if (reply) {
    formData.append('comment[topic_id]', reply.topicId)
    formData.append('inbox_alarm_id', reply.alarmId)
    return
  }

  const topicId = controller.currentTopicId || controller._mainTopicId
  if (topicId) formData.append('comment[topic_id]', topicId)
  if (controller._isInboxSystemTopic && !editingId) {
    formData.append('inbox_alarm_id', controller._inboxAlarmId || '')
  }
}

// A failed inbox reply keeps the notification it was written for. Only when that
// notification is gone, or none was shown, does the form pick the latest one, so
// the indicator names the new target before the user sends again.
function refreshInboxReplyTarget(controller) {
  if (!controller._isInboxSystemTopic || controller._attentionReply) return
  const id = controller._inboxAlarmId
  if (id && document.getElementById(`comment_${id}`)) return
  controller._showInboxReplyTarget(controller._findLatestAlarm())
}

export function buildCommentRequest(creativeId, body, editingId) {
  const collectionUrl = `/creatives/${creativeId}/comments`
  const url = editingId ? `${collectionUrl}/${editingId}` : collectionUrl
  const method = editingId ? 'PATCH' : 'POST'
  return () => fetchCommentRequest(url, { method, body })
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
  return parseCommentResponse(response).then((html) => htmlForSelectedTopic(retryState, html))
}

// The comment saved for an attention reply belongs to the notification's
// topic. It joins the list only when that topic is the one selected underneath.
function htmlForSelectedTopic(controller, html) {
  const reply = controller._attentionReplyInFlight
  controller._attentionReplyInFlight = null
  return reply && reply.topicId !== String(controller.currentTopicId ?? '') ? '' : html
}
