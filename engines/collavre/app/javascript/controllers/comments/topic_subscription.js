import { createSubscription } from "../../services/cable"

// The legacy key is adopted only as a stand-in for a preference the server
// does not hold yet. A winning empty pick or a revisioned cleared preference
// is an All Messages selection — it just names no topic, so adopting the
// legacy value would hand the user back a topic they did not ask for and
// persist it. The caller knows whether the empty value is intentional.
//
// The key still goes either way: an intentional empty selection supersedes
// it, so leaving it behind would only re-apply a value the user moved off.
export function migrateLocalStorage(owner, { keepEmptySelection = false } = {}) {
    const key = `collavre_creative_${owner.creativeId}_last_topic`
    const localValue = localStorage.getItem(key)
    if (localValue && !owner.serverLastTopicId && !keepEmptySelection) {
        owner.serverLastTopicId = localValue
        // The migration is a save like any other. Giving it a client id
        // prevents its broadcast from being mistaken for another session's
        // update if the user chooses a topic before that echo arrives.
        owner.flushSaveLastTopic(localValue)
    }
    localStorage.removeItem(key)
}

export function subscribe(owner, { preservePendingSelfEchoes = false } = {}) {
    const creativeId = owner.creativeId
    if (!creativeId) return

    if (owner.topicsSubscription && owner.subscribedCreativeId === String(creativeId)) return

    if (owner.topicsSubscription) owner.unsubscribe({ preservePendingSelfEchoes })

    owner.subscribedCreativeId = String(creativeId)
    owner.topicsSubscription = createSubscription(
        { channel: 'TopicsChannel', creative_id: owner.creativeId },
        {
            received: (data) => owner.handleTopicMessage(data),
            disconnected: () => owner.selfEchoClaims.handleSubscriptionDisconnected(),
            // A refused subscription is different: it is not retried, so
            // nothing outstanding or queued on this stream can ever settle.
            // Claims for another creative may still settle if the popup returns.
            rejected: () => owner.selfEchoClaims.dropForCreative(creativeId),
        }
    )
}

export function unsubscribe(owner, { preservePendingSelfEchoes = false } = {}) {
    if (owner.topicsSubscription) {
        owner.topicsSubscription.unsubscribe()
        owner.topicsSubscription = null
    }
    owner.subscribedCreativeId = null
    // The stream is per creative, so echoes still owed to us on the one we
    // are leaving are not coming and nothing can settle their claims.
    // Unlike a dropped connection, there is no reconnect to wait for.
    if (!preservePendingSelfEchoes) owner.selfEchoClaims.dropAll()
}
