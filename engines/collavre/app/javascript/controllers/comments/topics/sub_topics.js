import csrfFetch from '../../../lib/api/csrf_fetch'
import { alertDialog } from '../../../lib/utils/dialog'
import { renderMarkdownInContainer } from '../../../lib/utils/markdown'
import { escapeHtmlAttribute } from '../../../lib/html_escape'
import { topicMarkerHtml } from '../../../lib/topic_markers'
import { markPassage, clearPassage } from './anchor_passage'

// Sub-topics: topics that discuss one message of another topic (the server
// side is Topics::SubTopicStarter). In the strip they are folded under their
// parent chip and only shown while the parent or one of its sub-topics is
// open; the message a sub-topic was started from stays in view beside (wide
// fullscreen chat) or above its chat, with the discussed passage marked.

function findTopic(controller, topicId) {
    if (!topicId) return null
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

function listController(controller) {
    return controller.application.getControllerForElementAndIdentifier(controller.element, 'comments--list')
}

function addListedTopic(controller, topic) {
    if (findTopic(controller, topic.id)) return

    controller.topics = [...(controller.topics || []), topic]
    controller.renderTopics(controller.topics, controller.canManageTopics, controller.canCreateTopic,
        controller.canSetPrimaryAgent)
}

async function errorMessage(controller, response) {
    const fallback = controller.element.dataset.subTopicStartError || 'Unable to start the sub-topic.'
    try {
        return (await response.json()).error || fallback
    } catch {
        return fallback
    }
}

// The text selected inside the message body, if any: it narrows the
// sub-topic to that passage.
function selectedPassage(commentEl) {
    const selection = window.getSelection()
    if (!selection || selection.isCollapsed || !selection.rangeCount) return null

    const content = commentEl.querySelector('.comment-content')
    if (!content?.contains(selection.getRangeAt(0).commonAncestorContainer)) return null

    return selection.toString().trim() || null
}

// The "Sub-topic" button on a message, or on the pinned original of an open
// sub-topic (another passage of the same message).
export function startFromMessage(controller, event) {
    event.preventDefault()
    const sourceEl = event.currentTarget.closest('.comment-item, .sub-topic-anchor')
    const commentId = sourceEl?.dataset.commentId || sourceEl?.dataset.anchorCommentId
    if (!commentId) return

    const quote = selectedPassage(sourceEl)
    window.getSelection()?.removeAllRanges()
    return startSubTopic(controller, commentId, quote)
}

// Starts the sub-topic for a message (or reopens the one that already exists
// for the same message and selection) and opens it.
export async function startSubTopic(controller, commentId, quote = null) {
    if (!controller.creativeId || !commentId || controller._startingSubTopic) return

    controller._startingSubTopic = true
    try {
        const response = await csrfFetch(`/creatives/${controller.creativeId}/sub_topics`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
            body: JSON.stringify({ comment_id: commentId, quote: quote || null }),
        })
        if (!response.ok) return alertDialog(await errorMessage(controller, response))

        const topic = await response.json()
        // The "created" broadcast may not have arrived yet (and never does when
        // an existing sub-topic is reopened), so list the topic ourselves.
        addListedTopic(controller, topic)
        // Selecting text ticks the message's checkbox; that selection belongs
        // to the chat being left.
        listController(controller)?.clearSelection?.()
        controller.selectTopic(String(topic.id), { userInitiated: true })
    } catch (error) {
        console.error('Failed to start sub-topic', error)
    } finally {
        controller._startingSubTopic = false
    }
}

function hideAnchorPanel(panel) {
    clearPassage()
    panel.hidden = true
    panel.replaceChildren()
    delete panel.dataset.topicId
}

// Shows the pinned original for a sub-topic, hides the panel for any other
// selection. Called for every topic change.
export async function refreshAnchorPanel(controller, topicId) {
    if (!controller.hasAnchorPanelTarget) return

    const panel = controller.anchorPanelTarget
    const version = controller._anchorPanelVersion = (controller._anchorPanelVersion || 0) + 1
    if (!findTopic(controller, topicId)?.parent_topic_id) return hideAnchorPanel(panel)
    if (panel.dataset.topicId === String(topicId)) return

    try {
        const response = await fetch(`/creatives/${controller.creativeId}/sub_topics/${topicId}`,
            { headers: { Accept: 'text/html' }, credentials: 'same-origin' })
        const html = response.ok && response.status !== 204 ? await response.text() : null
        if (version !== controller._anchorPanelVersion) return
        if (!html) return hideAnchorPanel(panel)

        // Server-rendered partial (ERB-escaped); the message body is markdown
        // text rendered the same way as in the message list.
        panel.innerHTML = html
        renderMarkdownInContainer(panel)
        panel.dataset.topicId = String(topicId)
        panel.hidden = false
        markPassage(panel)
    } catch (error) {
        console.error('Failed to load sub-topic anchor', error)
        if (version === controller._anchorPanelVersion) hideAnchorPanel(panel)
    }
}

// "← #parent" in the pinned original: back to the parent topic, scrolled to
// the message this sub-topic was started from.
export function openAnchorSource(controller, event) {
    const { topicId, commentId } = event.currentTarget.dataset
    if (!topicId) return

    controller.selectTopic(topicId, { userInitiated: true })
    const list = listController(controller)
    if (!list || !commentId) return

    list.highlightAfterLoad = commentId
    list.highlightCreativeId = String(list.creativeId || '')
    list.resetToLatest()
}
