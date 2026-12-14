import csrfFetch from '../../../lib/api/csrf_fetch'
import { alertDialog } from '../../../lib/utils/dialog'
import { escapeHtmlAttribute, escapeHtmlText } from '../../../lib/html_escape'
import { topicMarkerHtml } from '../../../lib/topic_markers'
import { selectCreatedTopic } from './topic_creation_actions'

// Sub-topics: topics that discuss one message of another topic (the server
// side is Topics::SubTopicStarter). They have no chip of their own in the
// strip: the parent chip carries a "↳ N" badge that opens the list of them
// (./sub_topic_list_popup), and while one is open the parent chip stays lit
// and a breadcrumb above the messages leads back to it. A sub-topic starts
// from a passage selected in a message: that message is shown beside the
// sub-topic's chat (comments/sub_topic_source) and the passage becomes a quote
// in the composer, so asking about it or reviewing it works as in any topic.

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

const BADGE_ACTIONS = ['pointerdown', 'pointerup', 'pointercancel', 'click']
    .map(type => `${type}->comments--topics#subTopicListBadge`).join(' ')

// "↳ N" on a parent chip: how many sub-topics hang off the topic, lit when one
// of them has unread messages. Pressing it lists them.
export function subTopicCountHtml(controller, parentId, subTopics) {
    if (!subTopics.length) return ''

    const unread = subTopics.some(topic => topic.unread_count > 0) ? ' topic-sub-count--unread' : ''
    const title = (controller.element.dataset.subTopicCountTitle || '%{count} sub-topics')
        .replace('%{count}', subTopics.length)
    return `<button type="button" class="topic-sub-count${unread}" data-action="${BADGE_ACTIONS}" data-parent-topic-id="${escapeHtmlAttribute(String(parentId))}" aria-haspopup="listbox" aria-expanded="false" title="${escapeHtmlAttribute(title)}" aria-label="${escapeHtmlAttribute(title)}">↳ ${subTopics.length}</button>`
}

// The sub-topic `topicId` names, as long as its parent has a chip to stand
// behind; null for any other topic.
export function openSubTopic(controller, topicId) {
    const topic = topicId ? findTopic(controller, topicId) : null
    if (!topic?.parent_topic_id) return null

    const parent = (controller.topics || []).find(candidate => String(candidate.id) === String(topic.parent_topic_id))
    return parent ? { topic, parent } : null
}

// The chip that stands for `topicId` in the strip: the parent's for a
// sub-topic, its own otherwise. Empty for All Messages.
export function familyRootId(controller, topicId) {
    if (!topicId) return ''
    return String(openSubTopic(controller, topicId)?.parent.id || topicId)
}

// The sub-topics of `parentId`, the ones with unread messages first and then
// the most recently started.
export function subTopicsOf(controller, parentId) {
    return (controller.topics || [])
        .filter(topic => String(topic.parent_topic_id) === String(parentId))
        .sort((a, b) => (b.unread_count > 0) - (a.unread_count > 0) || b.id - a.id)
}

// "← #Parent › ↳ Sub-topic" above the messages of an open sub-topic: where the
// chat is, and the way back to the topic the discussion hangs off.
export function subTopicCrumbHtml(controller, { topic, parent }) {
    const back = (controller.element.dataset.subTopicBackText || 'Back to #%{topic}').replace('%{topic}', parent.name)
    const parentName = escapeHtmlText(parent.display_name || parent.name || '')
    return `<button type="button" class="sub-topic-crumb-back" data-action="click->comments--topics#select" data-id="${escapeHtmlAttribute(String(parent.id))}" title="${escapeHtmlAttribute(back)}" aria-label="${escapeHtmlAttribute(back)}"><span aria-hidden="true">←</span> ${topicMarkerHtml(parent, controller.element)}${parentName}</button>` +
        '<span class="sub-topic-crumb-separator" aria-hidden="true">›</span>' +
        `<span class="sub-topic-crumb-name" title="${escapeHtmlAttribute(topic.anchor_quote || topic.name || '')}"><span aria-hidden="true">↳</span> ${escapeHtmlText(topic.name || '')}</span>`
}

export function renderSubTopicCrumb(controller) {
    if (!controller.hasSubTopicCrumbTarget) return

    const open = openSubTopic(controller, controller.currentTopicId)
    controller.subTopicCrumbTarget.hidden = !open
    controller.subTopicCrumbTarget.innerHTML = open ? subTopicCrumbHtml(controller, open) : ''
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
async function openStartedSubTopic(controller, topic) {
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

        await openStartedSubTopic(controller, await response.json())
        if (quote) quoteInComposer(controller, commentId, quote, ranges)
    } catch (error) {
        console.error('Failed to start sub-topic', error)
    } finally {
        controller._startingSubTopic = false
    }
}
