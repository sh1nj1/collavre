// A last_topic_changed broadcast: another session (or this one) moved the
// user's saved topic preference for the creative. Our own save's echo settles
// its claim and is otherwise ignored; anything else that is not older than
// what we have seen becomes the new preference, and is followed unless a deep
// link currently owns the view or a pick made here is still being saved.

// Shows the preference a broadcast named. It is already saved — that is what
// the broadcast reports — so following never writes it back: the write-back
// would land as a newer revision from this session and, arriving late (a
// background tab's timers are throttled), pull the session that made the
// original pick off whatever it has picked since. A save a restore left
// queued here describes the preference the broadcast replaced and goes with
// it; a pick the user made here never gets this far (see hasUnsavedPick).
export function followBroadcastTopic(controller, id) {
    controller.reloadTopicSelection.clear(controller.creativeId)
    controller.cancelPendingSaveLastTopic()
    controller._pendingPick = null
    controller.selectTopic(id, { pick: false, persist: false })
}

// Is a pick made in this popup still on its way to the server — queued behind
// the debounce, or sent and not answered yet? The pick is recorded when the
// user clicks, but its save leaves up to half a second later (much later in a
// throttled background tab), so a broadcast arriving in between is no proof
// that the other session's pick is the newer one. A pick whose save was
// refused has neither a timer nor a claim, and yields to the broadcast.
function hasUnsavedPick(controller, effectiveCreativeId) {
    const pick = controller._pendingPick
    const streamCreativeId = String(effectiveCreativeId)
    if (!pick || String(controller.effectiveCreativeIdFor(pick.creativeId)) !== streamCreativeId) return false
    if (controller._saveLastTopicTimer !== null && controller._saveLastTopicTimer !== undefined) return true

    return controller.pendingSelfEchoes.some(clientId =>
        controller.pendingSelfEchoCreativeIds.get(clientId) === streamCreativeId &&
        !controller.acknowledgedPendingSelfEchoes.has(clientId))
}

export function applyLastTopicPreference(controller, { newTopicId, allMessages }) {
    const effectiveCreativeId = controller.effectiveCreativeId
    controller.setLastKnownRemoteTopicId(effectiveCreativeId, newTopicId)
    // The user has clicked a topic here and its save has not landed. Following
    // the broadcast would take them back off the topic they just opened and
    // drop that save. Keep the pick: its save lands after the one this
    // broadcast reports and becomes the preference every session follows.
    // Should the server refuse it as stale instead, the reload queued here
    // runs once the save settles and shows what the server kept.
    if (hasUnsavedPick(controller, effectiveCreativeId)) {
        controller.deferredLastTopicReconciliations.add(String(effectiveCreativeId))
        return
    }
    // A deep-link restore may have queued a write even when this broadcast
    // repeats the preference already in serverLastTopicId. The sibling
    // session still established that preference, so the queued one-shot link
    // must not write itself back over it.
    if (controller.hasDeepLinkSelection) controller.cancelPendingSaveLastTopic()
    const explicitSelectionChanged = allMessages !== controller._explicitAllMessagesSelection
    controller._explicitAllMessagesSelection = allMessages
    if (newTopicId !== controller.serverLastTopicId || explicitSelectionChanged) {
        controller.serverLastTopicId = newTopicId
        // A deep link keeps this view on its original conversation.
        if (!controller.hasDeepLinkSelection) {
            followBroadcastTopic(controller, newTopicId)
        }
    }
}

export function handleLastTopicChanged(controller, data) {
    // Broadcast is already scoped to the current user via user-specific channel
    const newTopicId = data.last_topic_id ? String(data.last_topic_id) : ""
    const allMessages = data.last_topic_all_messages === true
    const lastTopicRevision = controller.normalizeLastTopicRevision(data.last_topic_revision)
    // A retired ambiguous save remains non-actionable, but it can still have
    // committed after the request failed. Its revision must advance this
    // stream's high-water mark so an older in-flight GET cannot restore the
    // preference from before that save.
    if (!controller.pendingSelfEchoes.includes(data.client_id) && controller.isRetiredSelfEcho(data.client_id)) {
        controller.observeLastTopicRevision(controller.effectiveCreativeId, lastTopicRevision)
        return
    }
    // A linked shell can receive an echo before its load resolves the origin.
    // The claim already knows that effective stream, while effectiveCreativeId
    // still names the shell; advance the baseline on the claimed stream.
    const claimedEffectiveCreativeId = controller.pendingSelfEchoCreativeIds.get(data.client_id) || controller.effectiveCreativeId
    const isCurrentRevision = controller.observeLastTopicRevision(
        claimedEffectiveCreativeId,
        lastTopicRevision
    )
    const consumedSelfEcho = controller.consumeSelfEcho(data.client_id, lastTopicRevision)
    const orphanedSelfEcho = !consumedSelfEcho && controller.isLastTopicSaveFromThisTab(data.client_id)
    const hasNewerPendingPick = controller.reloadTopicSelection.hasPendingPickFor(claimedEffectiveCreativeId)
    if (consumedSelfEcho || (orphanedSelfEcho && hasNewerPendingPick)) {
        if (isCurrentRevision) {
            controller.setLastKnownRemoteTopicId(claimedEffectiveCreativeId, newTopicId)
        }
        controller.retryDeferredLastTopicReconciliation(claimedEffectiveCreativeId)
        return
    }
    if (!isCurrentRevision) return
    applyLastTopicPreference(controller, { newTopicId, allMessages })
}
