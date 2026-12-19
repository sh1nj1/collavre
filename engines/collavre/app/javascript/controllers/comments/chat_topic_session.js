// The topic strip publishes the selection. Each consumer must finish work
// for the previous topic (drafts, read receipts) before adopting the new one.
export function setListTopic(list, topicId) {
  list.currentTopicId = topicId
}

export function acceptTopicChange(list, topicId) {
  if (list.currentTopicId !== undefined && String(list.currentTopicId || '') === String(topicId || '')) return false
  list.flushPendingRead()
  setListTopic(list, topicId)
  // Opening the popup will load the highlighted window itself.
  return !list.suppressTopicChangeLoad
}

export function resetFormTopic(form) {
  form.currentTopicId = ''
  form._mainTopicId = null
}

export function applyFormTopic(form, detail) {
  form.currentTopicId = detail.topicId
  form.readOnlyTopic = detail.readOnly || false
  form._isInbox = detail.isInbox || false
  form._systemTopicId = detail.systemTopicId || null
  form._mainTopicId = detail.mainTopicId || null
}

export function resolveServerTopic(list, topicId, loadVersion) {
  if (String(list.currentTopicId || '') !== String(topicId)) {
    // Stamp the originating request before the synchronous change event.
    // Its list is already loading, but the form and archived chips must switch.
    setListTopic(list, topicId)
    list._serverTopicRequestVersion = loadVersion
    window.dispatchEvent(new CustomEvent('comments--topics:update-selection', { detail: { topicId } }))
    const topics = list.popupController?.topicsController
    if (!topics) return
    topics.setOverrideTopicId(topicId)
    topics.selectTopic(topicId)
  }
  list.listTarget.dataset.currentTopicId = list.currentTopicId || ''
}
