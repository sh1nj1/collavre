import { snapshotUrl } from './visible_counts'

// Membership stays available while the archive is collapsed. Never expose
// those ID-only records as choices in the strip or the search popup.
export async function fetchArchive(creativeId) {
    const response = await fetch(snapshotUrl(creativeId, 'only'))
    if (!response.ok) throw new Error(`Archive request failed (${response.status})`)
    return (await response.json()).archived_topics
}

export function loadArchive(controller) {
    if (!controller.archiveDeferred) return
    const version = controller._loadTopicsVersion
    if (controller.archiveRequest?.version === version) return controller.archiveRequest.promise

    const promise = fetchArchive(controller.creativeId).then(topics => {
        if (version !== controller._loadTopicsVersion) return
        // The ID-only cache keeps following "deleted" broadcasts while this
        // request is in flight, and removeTopic() does not bump the load
        // version. Keep only what is still a member so an older response
        // cannot bring a deleted topic back.
        const members = new Set((controller.archivedTopics || []).map(topic => String(topic.id)))
        controller.archivedTopics = topics.filter(topic => members.has(String(topic.id)))
        controller.archiveDeferred = false
        controller.pruneArchivedBadges()
        if (controller.showingArchived) {
            controller.renderTopics(controller.topics, controller.canManageTopics, controller.canCreateTopic, controller.canSetPrimaryAgent)
            controller.scrollToActiveTopic()
        }
        controller.refreshOpenTopicListPopup()
    }).catch(error => {
        if (version === controller._loadTopicsVersion) {
            controller.showingArchived = false
            console.error('Failed to load archived topics', error)
        }
    }).finally(() => {
        if (controller.archiveRequest?.version === version) controller.archiveRequest = null
    })
    controller.archiveRequest = { version, promise }
    return promise
}
