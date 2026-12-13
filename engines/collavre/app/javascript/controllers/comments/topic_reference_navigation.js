import { shouldUseDefaultNavigation } from '../../lib/utils/creative_link_navigation'

export function followTopicReference(controller, event, target) {
  const topicLink = target.closest('.comment-topic-switch')
  const topicId = topicLink ? topicLink.dataset.topicId : linkedTopicId(controller, event, target.closest('a[href]'))
  if (!topicId) return false

  event.preventDefault()
  const commentId = topicLink?.dataset.commentId
  if (commentId) showMessage(controller, commentId)
  else controller.switchToTopic(topicId)
  return true
}

// Opens the message where it was written, as a link to it does: the list
// loads the messages around it and the server answers with its topic.
function showMessage(controller, commentId) {
  controller.flushPendingRead()
  controller.highlightAfterLoad = commentId
  controller.highlightCreativeId = String(controller.creativeId || '')
  controller.resetToLatest()
}

function linkedTopicId(controller, event, link) {
  if (!link || shouldUseDefaultNavigation(event, link)) return null

  const match = link.getAttribute('href').match(/^\/creatives\/(\d+)\?topic_id=(\d+)$/)
  if (!match || match[1] !== String(controller.creativeId)) return null

  const topicId = match[2]
  const topics = controller.popupController?.topicsController
  const loadedTopics = [...(topics?.topics || []), ...(topics?.archivedTopics || [])]
  return loadedTopics.some(topic => String(topic.id) === topicId) ? topicId : null
}
