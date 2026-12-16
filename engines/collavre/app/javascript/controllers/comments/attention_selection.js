// The pane overlays a real topic. Remember which one so a different saved
// conversation (for example, from another device) takes precedence.
export default class AttentionSelection {
    constructor(inboxId) {
        this.key = `collavre:attention:${inboxId}`
    }

    savedTopicId() {
        if (this.storageUnavailable) return this.topicId ?? null
        try {
            return localStorage.getItem(this.key)
        } catch {
            return this.topicId ?? null
        }
    }

    matches(topicId) {
        return this.savedTopicId() === topicId
    }

    remember(topicId) {
        this.topicId = topicId
        try {
            if (topicId === null) localStorage.removeItem(this.key)
            else localStorage.setItem(this.key, topicId)
        } catch {
            // Keep the choice in this popup when storage is unavailable.
            this.storageUnavailable = true
        }
    }
}
