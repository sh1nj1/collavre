// The three sources the selected topic is read from, highest first:
// overrideTopicId (one-shot, set by deep-link) → URL ?topic_id= →
// serverLastTopicId (the saved preference). overrideTopicId is a plain JS
// property (not a Stimulus value) because it is transient per popup session
// and should not survive connect/disconnect cycles.

export function reservedTopics(data) {
    return {
        isInbox: !!data.is_inbox,
        attentionTopicId: data.attention_topic_id,
        attentionCount: data.attention_count,
        systemTopicId: data.system_topic_id ? String(data.system_topic_id) : null,
        mainTopicId: data.main_topic_id ? String(data.main_topic_id) : null,
    }
}

export function urlTopicId() {
    return new URLSearchParams(window.location.search).get('topic_id')
}

function hasOverride(controller) {
    return controller.overrideTopicId !== undefined && controller.overrideTopicId !== null
}

export function currentTopicIdOf(controller) {
    if (hasOverride(controller)) {
        return controller.overrideTopicId
    }

    const linkedTopicId = urlTopicId()
    if (linkedTopicId) return linkedTopicId

    return controller.serverLastTopicId || ""
}

// Is one of the two sources above the preference still set? Not the same
// question as "is the getter's answer nonempty" — an override of "" outranks
// the preference just as a named one does.
export function hasDeepLinkSelection(controller) {
    if (hasOverride(controller)) return true

    return Boolean(urlTopicId())
}

// Drop ?topic_id= when it names the topic being archived. It is a selection
// source in its own right and survives every reload, so leaving it would
// re-select the topic the user just archived out of. replaceState, not a
// navigation: the chat state around it must stay put.
export function clearUrlTopicId(topicId) {
    const url = new URL(window.location.href)
    if (url.searchParams.get('topic_id') !== String(topicId)) return

    url.searchParams.delete('topic_id')
    window.history.replaceState(window.history.state, '', url.toString())
}

// A topic leaving the strip — archived or deleted — has to leave both
// sources that outrank serverLastTopicId in the currentTopicId getter.
// Assigning "" only touches the preference, so on its own the getter goes
// on naming the gone topic and every later restoreSelection() finds it
// unknown and resets to Main, discarding whatever the user picked instead.
export function releaseDeepLinkSelection(controller, topicId) {
    controller.clearOverrideTopicId()
    clearUrlTopicId(topicId)
}

export function releaseSelectionSourcesOtherThan(controller, id) {
    if (hasOverride(controller) && String(controller.overrideTopicId) !== String(id)) {
        controller.clearOverrideTopicId()
    }

    const linkedTopicId = urlTopicId()
    if (linkedTopicId && linkedTopicId !== String(id)) {
        clearUrlTopicId(linkedTopicId)
    }
}

// Main backs the attention pane without becoming a saved choice. Restore
// against the actual preference so a re-render never promotes this fallback.
export function visibleTopicIdOf(controller) {
    const selected = currentTopicIdOf(controller)
    if (selected || !controller.isInbox || controller._explicitAllMessagesSelection || hasDeepLinkSelection(controller)) return selected
    return controller.mainTopicId || ""
}

export function restoreFallback(controller, preservePreference) {
    const inboxFallback = Boolean(controller.isInbox && !preservePreference)
    if (inboxFallback) controller.serverLastTopicId = ""
    // An interim render before topics load has no Main id. Never save that
    // placeholder as an explicit All Messages selection.
    const persist = Boolean(controller.mainTopicId) && !preservePreference && !inboxFallback
    controller.selectTopic(controller.mainTopicId || "", { pick: false, persist, inboxFallback })
}

// A restored conversation can change underneath the virtual inbox pane.
// Only a deliberate topic pick should dismiss it.
export function selectionDetail(controller, id, { inboxFallback, pick, userInitiated }) {
    const detail = controller.changeDetail(id, inboxFallback)
    if (controller.isInbox && !pick) detail.restoring = true
    if (controller.isInbox && userInitiated) detail.userInitiated = true
    return detail
}
