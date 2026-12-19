import { loadArchive } from './topics/deferred_archive'
import * as unread from './topics/unread_counts'
import * as sources from './topics/selection_sources'
import * as subTopics from './topics/sub_topics'

// keepEmptySelection: the caller established that All Messages is an
// intentional selection, either from a pick that outran this load or from
// the explicit All Messages server preference. It names no topic,
// so it cannot be restored from a topic list and must be reapplied. Without
// this the Main fallback below treats it as "nothing selected", navigates
// away from it and persists Main. A prior interim restore may also have
// dispatched Main, so reapplying sends the authoritative empty selection
// to downstream controllers again.
export function restoreSelection(owner, { keepEmptySelection = owner._explicitAllMessagesSelection } = {}) {
    const lastTopicId = sources.currentTopicIdOf(owner)
    // A deep link controls this popup's view, but it is not a replacement
    // for the saved preference. Replaying the linked selection after a
    // preference broadcast must therefore update the UI without writing the
    // link back over that newer server value.
    const preservePreference = owner.hasDeepLinkSelection
    // archiveTopic() switched away from this topic on purpose. The server
    // preference still names it until the debounced save lands, so accept
    // the local intent over the stale server answer for that window.
    if (lastTopicId && String(lastTopicId) !== owner.archivedAwayTopicId) {
        // Validate against the topic data, not the rendered DOM. An archived
        // topic is still readable and writable — archiving hides it from the
        // strip, it does not close the conversation. A DOM lookup would bounce
        // the user back to Main every time the archived section is collapsed,
        // because collapsed chips are never rendered. selectTopic expands the
        // section when the selection lands inside it.
        const known = [ ...(owner.topics || []), ...(owner.archivedTopics || []) ]
        if (known.some(t => String(t.id) === String(lastTopicId))) {
            // Restoring is not a navigation, so it must not undo a collapse
            // the user chose while sitting in this very topic. Only
            // restoreSelection is suppressed; every other selectTopic caller
            // is the user going somewhere, and reveals normally.
            const reveal = owner.archivedCollapsedTopicId !== String(lastTopicId)
            owner.selectTopic(lastTopicId, { reveal, pick: false, persist: !preservePreference })
            return
        }
    }

    if (keepEmptySelection && !lastTopicId) {
        owner.selectTopic("", { pick: false, persist: !preservePreference })
        return
    }

    if (preservePreference && !lastTopicId) {
        owner.selectTopic("", { pick: false, persist: false })
        return
    }

    sources.restoreFallback(owner, preservePreference)
}

// An archived topic can be opened from the topic strip, the topic-list popup,
// a deep link, or a restored last-topic. Expand the archived section from this
// one choke point so the strip always shows which topic is open.
export function revealArchivedTopic(owner, id) {
    if (!id || owner.showingArchived) return
    if (!owner.isArchivedTopic(id)) return

    // Reaching here is a deliberate navigation into the section, so an
    // earlier collapse no longer describes what the user wants.
    owner.archivedCollapsedTopicId = null
    owner.showingArchived = true
    loadArchive(owner)
    owner.renderTopics(owner.topics, owner.canManageTopics, owner.canCreateTopic, owner.canSetPrimaryAgent)
}

// --- Selection

export function select(owner, event) {
    // Ignore if clicking on delete button (though stopPropagation should handle it)
    if (event.target.closest('.delete-topic-btn')) return
    if (event.target.closest('.cron-badge-wrapper')) return
    // Ignore if clicking on edit input
    if (event.target.closest('.topic-edit-input')) return

    // Navigate to source topic when clicking branch icon
    if (event.target.closest('.topic-branch-icon')) {
        const sourceTopicId = event.currentTarget.dataset.sourceTopicId
        if (sourceTopicId) {
            owner.selectTopic(sourceTopicId, { userInitiated: true })
            return
        }
    }

    const id = event.currentTarget.dataset.id

    // If clicking on already active topic (not Main), show edit mode
    const selectedTopic = [ ...(owner.topics || []), ...(owner.archivedTopics || []) ]
        .find(topic => String(topic.id) === String(id))
    if (id && String(owner.currentTopicId) === String(id) && owner.canManageTopics && !selectedTopic?.read_only) {
        owner.showEditInput(event.currentTarget, id)
        return
    }

    owner.selectTopic(id, { userInitiated: true })
}

export function selectTopic(owner, id, { reveal = true, pick = true, persist = true, userInitiated = false, inboxFallback } = {}) {
    // Only restoreSelection() is guarded, so reaching selectTopic with this
    // id means the user deliberately went back into the archived topic.
    // The transition is over.
    if (owner.archivedAwayTopicId && String(id) === owner.archivedAwayTopicId) {
        owner.archivedAwayTopicId = null
    }
    if (reveal) owner.revealArchivedTopic(id)
    owner.updateSelectionUI(id, { pick, persist, pending: pick, userInitiated })
    if (userInitiated && pick && persist) owner.reloadTopicSelection.remember(id)
    unread.clearSelectionBadge(owner, id, pick)
    owner.dispatch("change", { detail: sources.selectionDetail(owner, id, { inboxFallback, pick, userInitiated }) })
}

export function changeDetail(owner, id, inboxFallback = false) {
    const topic = [ ...(owner.topics || []), ...(owner.archivedTopics || []) ]
        .find(candidate => String(candidate.id) === String(id))
    return {
        topicId: id,
        isInbox: owner.isInbox,
        ...(owner.attentionTopicId && { attentionTopicId: owner.attentionTopicId, attentionCount: owner.attentionCount }),
        ...(inboxFallback && { inboxFallback }),
        systemTopicId: owner.systemTopicId,
        mainTopicId: owner.mainTopicId,
        readOnly: topic?.read_only || false,
    }
}

export function updateSelectionUI(owner, id, { pick = true, persist = true, pending = false, userInitiated = false } = {}) {
    if (userInitiated) owner._topicScrollInterrupted = false
    owner.applySelection(id, { pick, persist, pending })
    // Update UI. A sub-topic has no chip, so its topic's chip stands for it.
    const chipId = subTopics.familyRootId(owner, id)
    if (chipId && owner.listTarget.querySelector('.topic-more') &&
        !Array.from(owner.listTarget.querySelectorAll('.topic-tag')).some(el => el.dataset.id === chipId)) {
        owner.renderTopics(owner.topics, owner.canManageTopics, owner.canCreateTopic, owner.canSetPrimaryAgent)
    }
    owner.listTarget.querySelectorAll('.topic-tag[data-id]').forEach(el => {
        const isActive = String(el.dataset.id) === String(id) || (Boolean(chipId) && el.dataset.id === chipId)
        el.classList.toggle('active', isActive)
        if (isActive) {
            el.classList.remove('has-new-messages')
        }
    })
    subTopics.renderSubTopicCrumb(owner)
    owner.scrollToActiveTopic()
}

export function handleTopicMoved(owner, event) {
    const { sourceCreativeId, topicId } = event.detail
    // Reload topics if the moved topic belonged to the currently viewed creative
    if (String(sourceCreativeId) === String(owner.creativeId)) {
        // If we were viewing the moved topic, switch to Main
        if (String(owner.currentTopicId) === String(topicId)) {
            owner._topicScrollInterrupted = false
            owner.fallbackFromRemovedTopic(topicId)
            owner.dispatch("change", { detail: { topicId: "", mainTopicId: owner.mainTopicId } })
        }
        owner.loadTopics()
    }
}

// Deletion and move tombstones mean "fall back to Main", not that the user
// picked All Messages. Do not queue a blank preference save while the topic
// reload is still pending, because the server records blank saves as an
// explicit All Messages choice.
export function fallbackFromRemovedTopic(owner, topicId) {
    owner.cancelPendingSaveLastTopic()
    if (String(owner._pendingPick?.topicId) === String(topicId)) owner._pendingPick = null
    // A link only protects a distinct saved preference behind it. If both
    // sources name the removed topic, releasing the link would otherwise
    // expose that same dead preference and select it again.
    const preservePreference = owner.hasDeepLinkSelection &&
        String(owner.serverLastTopicId) !== String(topicId)
    sources.releaseDeepLinkSelection(owner, topicId)
    if (!preservePreference) {
        owner.serverLastTopicId = ""
        owner._explicitAllMessagesSelection = false
    }
}

// A pick records new intent and releases conflicting selection sources.
// Restores keep those sources and only save a changed preference.
export function applySelection(owner, id, { pick = true, persist = true, pending = false } = {}) {
    if (persist) owner.serverLastTopicId = id ? String(id) : ""
    if (pick) {
        // selectTopic marks picks as pending; a blank direct setter is a
        // programmatic fallback after deletion/archive and should retain
        // the established Main fallback instead of becoming All Messages.
        if (id || pending) owner._explicitAllMessagesSelection = !id
        // Writing only the preference leaves the two sources that outrank it
        // in the getter still naming the topic being left, so the getter
        // keeps answering with it: the next renderTopics() lights the old
        // chip and the next restoreSelection() navigates back to it. Both
        // are one-shot pointers at a topic to open, and this selection has
        // moved off it. Dropped only when they disagree — a deep link that
        // resolved to the topic now being selected must keep outranking the
        // stale server last_topic_id for the rest of the popup session.
        sources.releaseSelectionSourcesOtherThan(owner, owner.serverLastTopicId)
        owner.selectionState.recordPick(
            owner._renderedCreativeId,
            owner.serverLastTopicId,
            { pending }
        )
    }
    if (persist && (pick || !owner.restoresSavedPreference(id))) owner.debounceSaveLastTopic(id)
}

// A restore of the topic the server is already known to hold has nothing
// to save. Saving it anyway is not harmless: it is a new revision from
// this session, and when it lands late it takes the user's other session
// back off whatever was picked there in the meantime.
export function restoresSavedPreference(owner, id) {
    return Boolean(id) && String(id) === owner.lastKnownRemoteTopicIdFor(owner.effectiveCreativeId)
}
