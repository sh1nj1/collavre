import { snapshotUrl, VisibleCounts } from './visible_counts'
import { fetchArchive } from './deferred_archive'
import { topicListOpen } from './topic_list_popup'
import { hasDeepLinkSelection } from './selection_sources'
import { applyUnreadCounts } from './unread_counts'

export async function fetchTopicSnapshot(controller, creativeId, version) {
    const defer = !controller.showingArchived && !topicListOpen(controller)
    const response = await fetch(snapshotUrl(creativeId, defer ? 'ids' : null))
    if (version !== controller._loadTopicsVersion) return
    if (response.status === 404) throw new Error(`Creative ${creativeId} not found`)
    if (!response.ok) return

    const data = await response.json()
    if (version !== controller._loadTopicsVersion) return
    if (data.archived_topic_ids?.length && needsArchive(controller, data)) {
        data.archived_topics = await fetchArchive(creativeId)
    }
    return data
}

function needsArchive(controller, data) {
    const selected = hasDeepLinkSelection(controller) ? controller.currentTopicId : data.last_topic_id
    return controller.showingArchived || topicListOpen(controller) ||
        data.archived_topic_ids.some(id => String(id) === String(selected))
}

function resetVisibleCounts(controller, deferred) {
    controller.visibleCounts?.observer.disconnect()
    controller.visibleCounts = deferred ? new VisibleCounts(controller) : null
}

export function applyTopicSnapshot(controller, data, version) {
    resetVisibleCounts(controller, data.counts_deferred)
    const ids = data.archived_topic_ids || []
    controller.archiveDeferred = ids.length > 0 && !data.archived_topics
    const overlay = controller._unreadCountsOverlay?.loadVersion === version
        ? controller._unreadCountsOverlay
        : null
    const topics = applyUnreadCounts(Array.isArray(data) ? data : data.topics, overlay)
    const canManage = Array.isArray(data) ? false : data.can_manage
    const canCreateTopic = Array.isArray(data) ? false : (data.can_create_topic ?? canManage)
    // Assigning an agent is authorized at :write, not :admin, so the
    // release control must follow the same capability — otherwise a
    // write collaborator can pin an agent by drag-and-drop and then
    // has no way to undo it. Falls back to canManage for a server
    // that predates the field.
    const canSetPrimaryAgent = Array.isArray(data) ? false : (data.can_set_primary_agent ?? canManage)
    controller.topics = topics
    controller.canManageTopics = canManage
    controller.canCreateTopic = canCreateTopic
    controller.canSetPrimaryAgent = canSetPrimaryAgent
    controller.archivedTopics = applyUnreadCounts(data.archived_topics || ids.map(id => ({ id })), overlay)
    controller.pruneArchivedBadges()
}
