// Per-topic unread counts. A new message only marks its chip right away; the
// numbers come from a debounced re-fetch of the topic list, which is merged
// into the cached topics (and into a load still in flight, via the overlay)
// without re-rendering the strip. The same re-fetch carries the sub-topics'
// message counts, which the list behind a "↳ N" badge shows.

import { refreshOpenSubTopicList } from './sub_topic_list_popup'

export const UNREAD_COUNT_REFRESH_DELAY = 250

// `overlay` is what a refresh fetched: { counts, messageCounts }.
export function applyUnreadCounts(topics = [], overlay = null) {
    if (!overlay) return topics

    const { counts, messageCounts } = overlay

    return topics.map(topic => {
        const id = String(topic.id)
        if (!counts.has(id)) return topic

        const merged = { ...topic, unread_count: counts.get(id) }
        if (messageCounts?.has(id)) merged.message_count = messageCounts.get(id)
        return merged
    })
}

function listedTopics(data) {
    const activeTopics = Array.isArray(data) ? data : data.topics
    return [...(activeTopics || []), ...(data.archived_topics || [])]
}

export function unreadCountsFrom(data) {
    return new Map(listedTopics(data).map(topic => [String(topic.id), Number(topic.unread_count) || 0]))
}

// Only sub-topics carry a message count.
export function messageCountsFrom(data) {
    return new Map(
        listedTopics(data)
            .filter(topic => topic.message_count != null)
            .map(topic => [String(topic.id), Number(topic.message_count) || 0])
    )
}

// Inbox restoration precedes Attention opening. Keep counts until a pick or confirmed read.
export function clearSelectionBadge(controller, id, pick = false) {
    if (id && (pick || !controller.isInbox)) controller.clearNewMessageBadge(id)
}

export function refreshParentUnreadMarkers(listEl, topics = []) {
    const unreadParents = new Set()
    for (const topic of topics) {
        if (topic.parent_topic_id && topic.unread_count > 0) unreadParents.add(String(topic.parent_topic_id))
    }
    listEl.querySelectorAll('.topic-tag[data-id]').forEach(chip => {
        chip.querySelector('.topic-sub-count')?.classList.toggle('topic-sub-count--unread', unreadParents.has(chip.dataset.id))
    })
}

export function refreshRenderedUnreadCounts(listEl, topics, archivedTopics) {
    const topicsById = new Map(
        [...(topics || []), ...(archivedTopics || [])]
            .map(topic => [String(topic.id), topic])
    )

    refreshParentUnreadMarkers(listEl, topics)
    listEl.querySelectorAll('.topic-tag[data-id]').forEach(topicEl => {
        const topic = topicsById.get(String(topicEl.dataset.id))
        if (!topic || topicEl.querySelector('.topic-edit-input')) return

        const count = Number(topic.unread_count) || 0
        const badge = topicEl.querySelector('.topic-unread-badge')
        if (count <= 0) {
            badge?.remove()
            return
        }
        if (badge) {
            badge.textContent = String(count)
            return
        }

        const newBadge = document.createElement('span')
        newBadge.className = 'topic-unread-badge'
        newBadge.textContent = String(count)
        topicEl.insertBefore(newBadge, topicEl.querySelector('button'))
    })
}

// One refresh at a time; a request arriving while one is in flight queues a
// single follow-up instead of piling up fetches.
export function scheduleUnreadCountRefresh(controller, visibleOnly = false) {
    if (!visibleOnly) controller.visibleCounts?.invalidate()
    if (controller._unreadCountRefreshInFlight) {
        controller._unreadCountRefreshQueued = true
        return
    }
    if (controller._unreadCountRefreshTimer) return

    controller._unreadCountRefreshTimer = setTimeout(() => {
        controller._unreadCountRefreshTimer = null
        controller._unreadCountRefreshInFlight = true
        controller.refreshUnreadCounts()
            .catch(error => console.error("Failed to refresh topic unread counts", error))
            .finally(() => {
                controller._unreadCountRefreshInFlight = false
                if (!controller._unreadCountRefreshQueued) return

                controller._unreadCountRefreshQueued = false
                scheduleUnreadCountRefresh(controller, true)
            })
    }, visibleOnly ? 0 : UNREAD_COUNT_REFRESH_DELAY)
}

export function cancelUnreadCountRefresh(controller) {
    controller.visibleCounts?.observer.disconnect()
    controller.visibleCounts = null
    clearTimeout(controller._unreadCountRefreshTimer)
    controller._unreadCountRefreshTimer = null
    controller._unreadCountRefreshQueued = false
}

async function fetchCounts(controller, creativeId) {
    if (controller.visibleCounts) return controller.visibleCounts.fetch(creativeId)
    const response = await fetch(`/creatives/${creativeId}/topics${controller.archiveDeferred ? '?archive=ids' : ''}`)
    if (response.ok) return response.json()
}

export async function refreshUnreadCounts(controller) {
    if (!controller.creativeId) return

    const creativeId = String(controller.creativeId)
    const loadVersion = controller._loadTopicsVersion
    const data = await fetchCounts(controller, creativeId)
    if (!data) return
    if (String(controller.creativeId) !== creativeId || controller._loadTopicsVersion !== loadVersion) return

    const counts = unreadCountsFrom(data)
    const messageCounts = messageCountsFrom(data)
    const overlay = controller._unreadCountsOverlay = { loadVersion, counts, messageCounts }
    controller.topics = applyUnreadCounts(controller.topics, overlay)
    controller.archivedTopics = applyUnreadCounts(controller.archivedTopics, overlay)
    if (controller.currentTopicId && !controller.isInbox) controller.clearNewMessageBadge(controller.currentTopicId)
    refreshRenderedUnreadCounts(controller.listTarget, controller.topics, controller.archivedTopics)
    controller.refreshOpenTopicListPopup()
    refreshOpenSubTopicList(controller)
}
