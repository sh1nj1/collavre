import csrfFetch from '../../../lib/api/csrf_fetch'
import { alertDialog } from '../../../lib/utils/dialog'
import { escapeHtmlAttribute } from '../../../lib/html_escape'
import { topicMarkerHtml } from '../../../lib/topic_markers'
import { selectCreatedTopic } from './topic_creation_actions'

// Sub-topics: topics that discuss one message of another topic (the server
// side is Topics::SubTopicStarter). In the strip they are folded under their
// parent chip and only shown while the parent or one of its sub-topics is
// open. A sub-topic starts from a passage selected in a message: that message
// leads the sub-topic's chat (the server lists it by reference) and the
// passage becomes a quote in the composer, so asking about it or reviewing it
// works as in any topic.

function findTopic(controller, topicId) {
    return [...(controller.topics || []), ...(controller.archivedTopics || [])]
        .find(topic => String(topic.id) === String(topicId)) || null
}

// Splits the listed topics into the ones shown at the top level and the
// sub-topics folded under each of them. A sub-topic whose parent is not
// listed (archived, or not loaded) is shown at the top level instead of
// disappearing.
export function groupSubTopics(topics) {
    const listedIds = new Set(topics.map(topic => String(topic.id)))
    const children = new Map()
    const roots = []
    topics.forEach(topic => {
        const parentId = topic.parent_topic_id ? String(topic.parent_topic_id) : null
        if (!parentId || !listedIds.has(parentId)) return roots.push(topic)

        if (!children.has(parentId)) children.set(parentId, [])
        children.get(parentId).push(topic)
    })
    return { roots, children }
}

const SUB_MARKER = '<span class="topic-sub-marker" aria-hidden="true">↳</span>'

// "↳ N" on a parent chip: how many sub-topics are folded under it, lit when
// one of them has unread messages (their own chips may be hidden).
function subTopicCountHtml(controller, subTopics) {
    if (!subTopics.length) return ''

    const unread = subTopics.some(topic => topic.unread_count > 0) ? ' topic-sub-count--unread' : ''
    const title = (controller.element.dataset.subTopicCountTitle || '%{count} sub-topics')
        .replace('%{count}', subTopics.length)
    return `<span class="topic-sub-count${unread}" title="${escapeHtmlAttribute(title)}">↳ ${subTopics.length}</span>`
}

// What a chip needs to know about folding. `marker` renders what stands in
// front of the name: the usual "#"/⚡ for a topic, "↳" for a folded sub-topic.
export const NO_FOLD = { classes: '', attributes: '', reorderable: true, countHtml: '', marker: topicMarkerHtml }

// For a top-level chip with `subTopics` folded under it.
export function parentFold(controller, subTopics) {
    return { ...NO_FOLD, countHtml: subTopicCountHtml(controller, subTopics) }
}

// For a sub-topic chip folded under `parentId`.
export function childFold(controller, parentId) {
    const collapsed = familyRootId(controller, controller.currentTopicId) !== String(parentId)
    return {
        ...NO_FOLD,
        classes: ` topic-sub${collapsed ? ' topic-sub-collapsed' : ''}`,
        attributes: ` data-parent-topic-id="${escapeHtmlAttribute(String(parentId))}"`,
        reorderable: false,
        marker: () => SUB_MARKER,
    }
}

// The top-level topic whose family `topicId` belongs to: its parent for a
// sub-topic, itself otherwise. Empty for All Messages.
export function familyRootId(controller, topicId) {
    if (!topicId) return ''
    const topic = findTopic(controller, topicId)
    return String(topic?.parent_topic_id || topicId)
}

// Selection changes without a re-render, so the fold follows it here.
export function applySubTopicVisibility(controller, topicId) {
    const rootId = familyRootId(controller, topicId)
    controller.listTarget.querySelectorAll('.topic-sub').forEach(chip => {
        chip.classList.toggle('topic-sub-collapsed', chip.dataset.parentTopicId !== rootId)
    })
}

async function errorMessage(controller, response) {
    const fallback = controller.element.dataset.subTopicStartError || 'Unable to start the sub-topic.'
    try {
        return (await response.json()).error || fallback
    } catch {
        return fallback
    }
}

function requestSubTopic(controller, commentId, quote) {
    return csrfFetch(`/creatives/${controller.creativeId}/sub_topics`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
        body: JSON.stringify({ comment_id: commentId, quote }),
    })
}

// Opened the way a topic created from the strip is: the selection is saved
// before the topics are reloaded, so neither a topic list fetched before the
// sub-topic existed nor the preference saved for the topic being left can
// take the selection back.
async function openSubTopic(controller, topic) {
    const topicId = String(topic.id)
    await selectCreatedTopic(controller, topicId)
    controller.dispatch('change', { detail: controller.changeDetail(topicId) })
}

function quoteInComposer(controller, commentId, quote, ranges) {
    controller.application.getControllerForElementAndIdentifier(controller.element, 'comments--form')
        ?.appendReviewQuote(commentId, quote, { type: 'question', ranges })
}

// Starts the sub-topic for the passage `quote` of a message (or reopens the
// one that already exists for the same passage), opens it and puts the
// passage in the composer as a question quote of the original message.
export async function startSubTopic(controller, commentId, quote, { ranges = [] } = {}) {
    if (!controller.creativeId || !commentId || controller._startingSubTopic) return

    controller._startingSubTopic = true
    try {
        const response = await requestSubTopic(controller, commentId, quote)
        if (!response.ok) return alertDialog(await errorMessage(controller, response))

        await openSubTopic(controller, await response.json())
        quoteInComposer(controller, commentId, quote, ranges)
    } catch (error) {
        console.error('Failed to start sub-topic', error)
    } finally {
        controller._startingSubTopic = false
    }
}
