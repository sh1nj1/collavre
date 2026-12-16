// The pane overlays a real topic. Remember which one so a different saved
// conversation (for example, from another device) takes precedence.
export default class AttentionSelection {
    constructor(inboxId) {
        this.key = `collavre:attention:${inboxId}`
    }

    matches(topicId) {
        if (this.storageUnavailable) return this.topicId === topicId
        try {
            return localStorage.getItem(this.key) === topicId
        } catch {
            return this.topicId === topicId
        }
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
