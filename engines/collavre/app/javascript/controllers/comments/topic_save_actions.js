export function debounceSaveLastTopic(owner, id) {
    owner.cancelPendingSaveLastTopic()
    // A linked shell can close before this debounce fires. Closing clears
    // the cached effective origin, and reopening another shell before the
    // callback runs would otherwise claim that shell's raw id even though
    // the save belongs to the stream selected here. Capture the requested
    // creative too: it is the PATCH endpoint, not the effective stream.
    const effectiveCreativeId = owner.effectiveCreativeId
    const creativeId = owner.creativeId
    owner._saveLastTopicTimer = setTimeout(() => {
        owner.flushSaveLastTopic(id, effectiveCreativeId, creativeId)
    }, 500)
}

// Drop a queued save without sending it. The timer closes over the id it
// was scheduled with, so a save that is no longer wanted cannot be talked
// out of its value — only cancelled.
export function cancelPendingSaveLastTopic(owner) {
    if (owner._saveLastTopicTimer !== undefined && owner._saveLastTopicTimer !== null) {
        clearTimeout(owner._saveLastTopicTimer)
        owner._saveLastTopicTimer = null
    }
}

export async function flushSaveLastTopic(
    owner,
    id,
    claimedEffectiveCreativeId = owner.effectiveCreativeId,
    requestedCreativeId = owner.creativeId
) {
    owner.cancelPendingSaveLastTopic()
    if (!requestedCreativeId) return

    const creativeId = requestedCreativeId
    const effectiveCreativeId = claimedEffectiveCreativeId
    const clientId = owner.newLastTopicSaveClientId()
    const pendingPick = owner._pendingPick
    // The subscription the echo of this save would arrive on. The claim is
    // taken inside the callback below, which runs whenever the save ahead
    // of it finishes — by then the stream may already be a different one,
    // and a claim taken against a stream we have left is owed a message
    // that cannot arrive.
    const generation = owner.subscriptionGenerationFor(effectiveCreativeId)
    // One save at a time. Two PATCHes in flight together are persisted in
    // whatever order the server finishes them, so the preference that
    // sticks need not be the last one picked. Waiting for the one in
    // flight is what makes the order they were picked in the order they
    // are written.
    const context = {
        id, creativeId, effectiveCreativeId, clientId, pendingPick, generation,
    }
    return owner.lastTopicSave.enqueue(context)
}

export function newLastTopicSaveClientId(owner) {
    return owner.saveOrderState.nextClientId()
}

export function retryDeferredLastTopicReconciliation(owner, creativeId) {
    const streamCreativeId = String(creativeId)
    if (!owner.deferredLastTopicReconciliations.has(streamCreativeId) ||
        String(owner.effectiveCreativeId) !== streamCreativeId) return

    owner.deferredLastTopicReconciliations.delete(streamCreativeId)
    owner.loadTopics()
}
