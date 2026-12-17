export function viewingTopicPayload(controller) {
  if (controller.element.classList.contains('attention-active')) {
    return { topic_id: controller.attentionTopicId || null }
  }

  const payload = { topic_id: controller.selectedTopicId }
  if (!controller.selectedTopicId && Array.isArray(controller.renderedAllTopicIds)) {
    payload.rendered_topic_ids = controller.renderedAllTopicIds
    if (controller.renderedAllIncludesLegacy) payload.rendered_legacy_topic = true
  }
  return payload
}
