import { setSubmitMode } from './submit_button_mode'

// In the inbox System topic the composer answers one notification. It starts on
// the latest one. A message's own Reply button pins that message instead, and a
// pin holds through new notifications, list reloads and sends until the user
// cancels it or leaves the topic. `form` is the comments--form controller.

const LABEL_LENGTH = 100
const TARGET_CLASS = 'inbox-reply-target'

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

// Highlights the message the indicator names, and only that one. Also run when a
// message (re)connects, so a re-rendered target keeps its highlight.
export function markInboxReplyTarget(form) {
  const id = form._inboxReplyIndicator && !form._attentionReply ? form._inboxAlarmId : null
  const target = id ? document.getElementById(`comment_${id}`) : null
  for (const item of document.querySelectorAll(`.comment-item.${TARGET_CLASS}`)) {
    if (item !== target) item.classList.remove(TARGET_CLASS)
  }
  target?.classList.add(TARGET_CLASS)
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
  // Ordinary topics also refresh here. Only clear the mode this helper owns.
  if (form.submitTarget.dataset.submitMode === 'inbox-reply') setSubmitMode(form.submitTarget, null)
  hideIndicator(form)
  if (form.hasQuoteCancelButtonTarget) form.quoteCancelButtonTarget.style.display = ''
}

// A reload while the user is writing keeps the target the answer was started
// for, as long as that message is still on the page.
function keepsShownTarget(form) {
  const id = form._inboxAlarmId
  return Boolean(id && form.textareaTarget.value.trim() && document.getElementById(`comment_${id}`))
}

export function updateInboxReplyMode(form, options) {
  applyInboxReplyMode(form, options)
  markInboxReplyTarget(form)
}

function applyInboxReplyMode(form, { listReloaded = false } = {}) {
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

// `item` is the .comment-item whose Reply button was pressed. The button is also
// shown in the inbox's All Messages view; there it opens the System topic first,
// and that topic change applies the pin.
export function pinInboxReplyTarget(form, item) {
  if (form._attentionReply || form.editingId) return false
  const inTopic = Boolean(form._isInboxSystemTopic)
  const list = inTopic ? null : systemTopicOpener(form)
  if (!inTopic && !list) return false

  form._inboxReplyPin = { id: item.dataset.commentId, label: labelFor(item.querySelector('.comment-content')) }
  if (inTopic) updateInboxReplyMode(form)
  else list.switchToTopic(form._systemTopicId)
  form.focusTextarea({ explicit: true })
  return true
}

// The list controller, when it can take the composer to the inbox System topic.
function systemTopicOpener(form) {
  return form._isInbox && form._systemTopicId ? form.listController : null
}

// The indicator's cancel button drops the pin; a form reset (after a send) does not.
export function unpinInboxReplyTarget(form, trigger) {
  if (trigger instanceof Event && !form._attentionReply) form._inboxReplyPin = null
}
