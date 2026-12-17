// Keep older clients and browsers without IntersectionObserver on eager counts.
export function snapshotUrl(creativeId, archive) {
    const query = new URLSearchParams()
    if (archive) query.set('archive', archive)
    if (typeof IntersectionObserver !== 'undefined') query.set('counts', 'defer')
    return `/creatives/${creativeId}/topics${query.size ? '?' + query : ''}`
}

// A topic may appear in both the strip and the searchable popup. Track the
// elements separately but request each id once, including children whose
// unread state lights the visible parent chip.
export class VisibleCounts {
    visible = new Set()
    loaded = new Set()

    constructor(controller) {
        this.controller = controller
        this.observer = new IntersectionObserver(entries => {
            let missing = false
            for (const { target, isIntersecting } of entries) {
                if (!isIntersecting) this.visible.delete(target)
                else {
                    this.visible.add(target)
                    if (!this.loaded.has(target.dataset.id)) missing = true
                }
            }
            if (missing) controller.scheduleUnreadCountRefresh(true)
        })
    }

    remove(row) {
        this.observer.unobserve(row)
        this.visible.delete(row)
    }

    invalidate() {
        this.loaded = new Set()
    }

    async fetch(creativeId) {
        const loaded = this.loaded
        const ids = new Set(Array.from(this.visible, row => row.dataset.id))
        for (const topic of this.controller.topics) {
            if (ids.has(String(topic.parent_topic_id))) ids.add(String(topic.id))
        }
        const missing = [...ids].filter(id => !this.loaded.has(id))
        const topics = []
        for (let i = 0; i < missing.length; i += 100) {
            const batch = missing.slice(i, i + 100)
            const response = await fetch(`/creatives/${creativeId}/topics?count_ids=${batch.join(',')}`)
            if (!response.ok) return
            topics.push(...(await response.json()).topics)
        }
        // A read or notification during the request queued a fresh lookup.
        if (loaded !== this.loaded || !topics.length) return
        topics.forEach(topic => loaded.add(String(topic.id)))
        return { topics }
    }
}
