import csrfFetch from "../../lib/api/csrf_fetch"

// Observe the byline so even a message taller than the panel can be read.
export default class NoticeReads {
    constructor(list, url) {
        this.list = list
        this.url = url
        this.visible = new Map()
        this.observer = new IntersectionObserver(entries => {
            for (const entry of entries) {
                if (entry.intersectionRatio >= 0.5) this.visible.set(entry.target, Date.now() + 550)
                else this.visible.delete(entry.target)
            }
            this.schedule()
        }, { root: list, rootMargin: "-40px 0px 0px", threshold: 0.5 })
        this.schedule = () => {
            clearTimeout(this.timer)
            if (!document.hidden && this.visible.size && !this.saving) {
                const next = Math.min(...this.visible.values())
                this.timer = setTimeout(() => this.save(), Math.max(0, next - Date.now()))
            }
        }
        this.visibilityChanged = () => {
            for (const line of this.visible.keys()) this.visible.set(line, Date.now() + 550)
            this.schedule()
        }
        document.addEventListener("visibilitychange", this.visibilityChanged)
    }

    observe(frame) {
        frame.querySelectorAll(".inbox-notice.unread .comment-byline").forEach(line => this.observer.observe(line))
    }

    stop() {
        this.observer.disconnect()
        this.visible.clear()
        clearTimeout(this.timer)
        document.removeEventListener("visibilitychange", this.visibilityChanged)
    }

    dueLines() {
        const lines = []
        for (const [line, due] of this.visible) {
            if (!this.list.contains(line)) this.visible.delete(line)
            else if (due <= Date.now()) lines.push(line)
            if (lines.length === 100) break
        }
        return lines
    }

    async save() {
        if (document.hidden) return
        const lines = this.dueLines()
        if (!lines.length) return this.schedule()
        this.saving = true
        try {
            const comment_ids = lines.map(line => line.closest("[data-comment-id]").dataset.commentId)
            const response = await csrfFetch(this.url, {
                method: "POST", headers: { "Content-Type": "application/json" },
                body: JSON.stringify({ comment_ids }),
            })
            if (!response.ok) return
            const { remaining } = await response.json()
            for (const line of lines) {
                this.observer.unobserve(line)
                this.visible.delete(line)
                line.closest(".inbox-notice")?.classList.remove("unread")
            }
            if (!remaining && this.list.contains(lines[0])) {
                this.list.querySelector('[data-attention-action="read"]')?.remove()
            }
        } catch {
            // Keep the dots on failure. Retry on the next visibility change.
            return
        } finally {
            this.saving = false
        }
        this.schedule()
    }
}
