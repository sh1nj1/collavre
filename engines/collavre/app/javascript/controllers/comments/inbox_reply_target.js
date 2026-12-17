import { setSubmitMode } from './submit_button_mode'

// In the inbox System topic the composer answers one notification. It starts on
// the latest one. A message's own Reply button pins that message instead, and a
// pin holds through new notifications, list reloads and sends until the user
// cancels it or leaves the topic. `form` is the comments--form controller.

const LABEL_LENGTH = 100

function labelFor(content) {
  const text = content?.textContent.trim() || ''
  return text.length > LABEL_LENGTH ? text.substring(0, LABEL_LENGTH) + '…' : text
}

function hideIndicator(form) {
  if (!form._inboxReplyIndicator) return
  form.quoteIndicatorTarget.style.display = 'none'
  form.quoteIndicatorTextTarget.textContent = ''
  form._inboxReplyIndicator = false
}

function showTarget(form, id, label) {
  form._inboxAlarmId = id
  form.quoteIndicatorTarget.style.display = ''
  form.quoteIndicatorTextTarget.textContent = label
  form._inboxReplyIndicator = true
}

// System messages have data-user-id="" (no user). Returns the content element
// of the last one in the list.
export function findLatestAlarm() {
  const items = document.querySelectorAll('#comments-list .comment-item')
  let latest = null
  for (const item of items) {
    if (!item.dataset.userId) latest = item
  }
  return latest?.querySelector('.comment-content') || null
}

export function showInboxReplyTarget(form, alarm) {
  const id = alarm?.closest('.comment-item')?.dataset.commentId
  if (alarm) return showTarget(form, id, labelFor(alarm))

  form._inboxAlarmId = id
  hideIndicator(form)
}

function leaveInboxReplyMode(form) {
  form._inboxReplyMode = false
  form._inboxReplyPin = null
  // Reset submit button if not in review mode
  if (form._reviewStore.isEmpty) setSubmitMode(form.submitTarget, null)
  hideIndicator(form)
  if (form.hasQuoteCancelButtonTarget) form.quoteCancelButtonTarget.style.display = ''
}

// A reload while the user is writing keeps the target the answer was started
// for, as long as that message is still on the page.
function keepsShownTarget(form) {
  const id = form._inboxAlarmId
  return Boolean(id && form.textareaTarget.value.trim() && document.getElementById(`comment_${id}`))
}

export function updateInboxReplyMode(form, { listReloaded = false } = {}) {
  if (form._attentionReply) return
  if (!form._isInboxSystemTopic) return leaveInboxReplyMode(form)

  form._inboxReplyMode = true
  const pin = form._inboxReplyPin
  // Only a pinned target can be cancelled; the latest notification is the default.
  if (form.hasQuoteCancelButtonTarget) form.quoteCancelButtonTarget.style.display = pin ? '' : 'none'
  if (pin) showTarget(form, pin.id, pin.label)
  else if (!(listReloaded && keepsShownTarget(form))) showInboxReplyTarget(form, findLatestAlarm())

  setSubmitMode(form.submitTarget, 'inbox-reply', form._getI18nText('inboxReplyButton', 'Reply'))
}

// `item` is the .comment-item whose Reply button was pressed.
export function pinInboxReplyTarget(form, item) {
  if (!form._isInboxSystemTopic || form._attentionReply || form.editingId) return false

  form._inboxReplyPin = { id: item.dataset.commentId, label: labelFor(item.querySelector('.comment-content')) }
  updateInboxReplyMode(form)
  form.focusTextarea({ explicit: true })
  return true
}

// The indicator's cancel button drops the pin; a form reset (after a send) does not.
export function unpinInboxReplyTarget(form, trigger) {
  if (trigger instanceof Event && !form._attentionReply) form._inboxReplyPin = null
}
