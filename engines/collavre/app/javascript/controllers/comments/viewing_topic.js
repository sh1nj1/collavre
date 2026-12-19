// @ts-check
/** @typedef {string | number | null | undefined} TopicId */
/** @param {{element: Element, selectedTopicId: TopicId, attentionTopicId?: TopicId, renderedAllTopicIds?: Array<string | number>, renderedAllIncludesLegacy?: boolean}} controller */
export function viewingTopicPayload(controller) {
  if (controller.element.classList.contains('attention-active')) {
    return { topic_id: controller.attentionTopicId || null }
  }

  /** @type {{topic_id: TopicId, rendered_topic_ids?: Array<string | number>, rendered_legacy_topic?: boolean}} */
  const payload = { topic_id: controller.selectedTopicId }
  if (!controller.selectedTopicId && Array.isArray(controller.renderedAllTopicIds)) {
    payload.rendered_topic_ids = controller.renderedAllTopicIds
    if (controller.renderedAllIncludesLegacy) payload.rendered_legacy_topic = true
  }
  return payload
}
