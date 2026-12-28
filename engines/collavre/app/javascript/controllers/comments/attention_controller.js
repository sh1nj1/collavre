import { responseError } from "../../lib/api/response_error"
import { toggleSelectionFromMessage } from "./message_selection"
import NoticeReads from "./notice_reads"
import { alertDialog, confirmDialog } from '../../lib/utils/dialog'
import AttentionSelection from "./attention_selection"
import { Controller } from "@hotwired/stimulus"
import { renderMarkdownInContainer } from "../../lib/utils/markdown"
import csrfFetch from "../../lib/api/csrf_fetch"
import { beginAttentionReply, endAttentionReply } from "./attention_reply"

const BADGE_ID = "desktop-inbox-attention-badge"
// While set, the chat composer is shown under the list to write a reply.
const REPLYING = "attention-replying"

// The read-only attention topic keeps the chat selection underneath it so
// replies, drafts and read pointers still belong to their original topics.
export default class extends Controller {
    static targets = [ "chip", "count", "pendingCount", "pane", "list", "state", "kind", "sort" ]
    static values = { url: String, inboxId: String, failedText: String, replyPlaceholder: String }

    connect() {
        this.state = "all"
        this.topicId = ""
        this.selection = new AttentionSelection(this.inboxIdValue)
        this.onTopicChange = (event) => this.topicChanged(event.detail || {})
        this.onPopupOpened = (event) => this.popupOpened(event.detail || {})
        this.onPopupClosed = () => this.popupClosed()
        this.onChatClick = (event) => { this.enterOnOpen = Boolean(event.detail?.button?.classList?.contains("inbox-menu-btn")) }
        this.onTopicChipClick = (event) => this.topicChipClicked(event)
        this.onStreamRender = (event) => this.badgeStreamed(event.target)
        this.onOutsideClick = (event) => {
            if (!this.replying || event.target.closest('#new-comment-form, [data-attention-action="reply"]')) return
            this.cancelReply()
        }
        document.addEventListener("click", this.onOutsideClick, true)
        this.onReplyEnded = (event) => this.replyEnded(event.detail || {})
        this.element.addEventListener("comments--form:attention-reply-ended", this.onReplyEnded)
        this.element.addEventListener("comments--topics:change", this.onTopicChange)
        this.element.addEventListener("comments-popup:opened", this.onPopupOpened)
        this.element.addEventListener("comments-popup:closed", this.onPopupClosed)
        this.element.addEventListener("click", this.onTopicChipClick, true)
        document.addEventListener("creative-comments-click", this.onChatClick, true)
        document.addEventListener("turbo:before-stream-render", this.onStreamRender)
    }

    disconnect() {
        this.reads?.stop()
        this.reads = null
        clearTimeout(this.refreshTimer)
        document.removeEventListener("click", this.onOutsideClick, true)
        this.element.removeEventListener("comments--form:attention-reply-ended", this.onReplyEnded)
        this.element.removeEventListener("comments--topics:change", this.onTopicChange)
        this.element.removeEventListener("comments-popup:opened", this.onPopupOpened)
        this.element.removeEventListener("comments-popup:closed", this.onPopupClosed)
        this.element.removeEventListener("click", this.onTopicChipClick, true)
        document.removeEventListener("creative-comments-click", this.onChatClick, true)
        document.removeEventListener("turbo:before-stream-render", this.onStreamRender)
    }

    get isOpen() { return !this.paneTarget.hidden }

    get replying() { return this.element.classList.contains(REPLYING) }

    // The chat composer, which a reply is written in.
    get composer() {
        return this.application.getControllerForElementAndIdentifier(this.element, "comments--form")
    }

    get chatList() {
        return this.application.getControllerForElementAndIdentifier(this.element, "comments--list")
    }

    get presence() {
        return this.application.getControllerForElementAndIdentifier(this.element, "comments--presence")
    }

    get ownInbox() {
        const creativeId = this.element.dataset.effectiveCreativeId || this.element.dataset.creativeId
        return Boolean(this.inboxIdValue) && String(creativeId) === this.inboxIdValue
    }

    // --- Following the popup and its topics

    topicChanged({ topicId, attentionTopicId, attentionCount, isInbox = this.available, inboxFallback = false, restoring, userInitiated }) {
        this.inboxFallback = inboxFallback
        const selected = String(topicId ?? "")
        const moved = selected !== this.topicId
        this.topicId = selected
        this.available = Boolean(isInbox) && this.ownInbox
        this.chipTarget.hidden = !this.available
        this.followSelection({ userInitiated, moved, restoring })
        this.updateAttentionTopic(attentionTopicId, attentionCount)
        // The list and presence bootstrap before comments-popup:opened.
        if (this.available && this.enterOnOpen && inboxFallback && !userInitiated) {
            this.previewingSelection = true
            this.activateChip()
        }
    }

    followSelection({ userInitiated, moved, restoring }) {
        if (!this.available) this.close()
        else if (userInitiated) {
            this.selection.remember(null)
            // The topic list bypasses chip clicks. Presence has already handled
            // this event under Attention, but the old rows may still be visible.
            const leavingAttention = this.element.classList.contains("attention-active")
            this.close({ reportPresence: leavingAttention, resume: leavingAttention && !moved })
        } else if (this.isOpen && moved) {
            if (restoring) this.selection.remember(this.topicId)
            else this.close({ reportPresence: true })
        }
    }

    updateAttentionTopic(attentionTopicId, attentionCount) {
        if (!this.available) this.attentionTopicId = null
        else if (attentionTopicId) {
            if (this.attentionTopicId !== attentionTopicId) this.showCount(attentionCount)
            this.attentionTopicId = attentionTopicId
        } else if (!this.attentionTopicId) this.refreshCount()
    }

    // The popup reuses the previous chat DOM while topics load. Paint the
    // saved chip now, but wait for the server preference before loading rows.
    onChatWillOpen({ creativeId, highlightId, topicId }) {
        if (this.previewingSelection) this.close()
        if (!this.inboxIdValue || String(creativeId) !== this.inboxIdValue) return
        if (highlightId || topicId || this.topicsController?.hasDeepLinkSelection) return
        if (this.isOpen || this.selection.savedTopicId() === null) return

        this.previewingSelection = true
        this.chipTarget.hidden = false
        this.activateChip()
    }

    popupOpened({ restoreSelection }) {
        if (this.previewingSelection) this.close()
        const enter = this.enterOnOpen
        this.enterOnOpen = false
        if (!this.available) return
        if (restoreSelection === false) return this.close()
        if (!enter && !restoreSelection) return
        if (enter && this.inboxFallback) this.selection.remember(this.topicId)
        else if (!this.selection.matches(this.topicId)) return

        this.state = "all"
        this.kindTarget.value = ""
        this.open()
    }

    popupClosed() {
        this.enterOnOpen = false
        this.close()
    }

    // A topic chip takes the list back. The chip of the topic that is still
    // selected underneath must not act as a second click on itself (rename).
    topicChipClicked(event) {
        const chip = event.target.closest("#comment-topics .topic-tag[data-id]")
        if (!chip) return
        if (this.available) this.selection.remember(null)
        if (!this.isOpen) return

        const sameTopic = String(chip.dataset.id ?? "") === this.topicId
        this.close({ resume: sameTopic })
        if (sameTopic) {
            event.stopPropagation()
            if (this.inboxFallback) this.selectBackingTopic()
        }
    }

    // --- The pane

    toggle() {
        this.selection.remember(this.isOpen ? null : this.topicId)
        if (!this.isOpen) return this.open()

        this.close({ resume: true })
        if (this.inboxFallback) this.selectBackingTopic()
    }

    get topicsController() {
        return this.application.getControllerForElementAndIdentifier(this.element, "comments--topics")
    }

    selectBackingTopic() {
        this.topicsController?.selectTopic(this.topicId, { userInitiated: true })
    }

    activateChip() {
        this.element.classList.add("attention-active")
        this.chipTarget.classList.add("active")
        this.chipTarget.setAttribute("aria-pressed", "true")
    }

    open() {
        this.chatList?.getCommentReadTracker().cancelPendingRead()
        this.activateChip()
        this.paneTarget.hidden = false
        this.presence?.reportViewingTopic()
        this.topicsController?.scrollToActiveTopic?.()
        this.load()
    }

    close({ resume = false, reportPresence = resume } = {}) {
        this.reads?.stop()
        this.reads = null
        this.previewingSelection = false
        clearTimeout(this.refreshTimer)
        this.cancelReply()
        this.element.classList.remove("attention-active")
        this.paneTarget.hidden = true
        this.chipTarget.classList.remove("active")
        this.chipTarget.setAttribute("aria-pressed", "false")
        if (reportPresence) this.presence?.reportViewingTopic()
        if (resume && this.chatList?.allNewerLoaded && !this.chatList.manualSearchQuery) {
            this.chatList.markCommentsRead()
        }
    }

    pickState(event) {
        this.state = event.currentTarget.dataset.state
        this.load()
    }

    load() {
        this.reads?.stop()
        this.reads = null
        clearTimeout(this.refreshTimer)
        this.cancelReply()
        this.stateTargets.forEach((button) => {
            button.setAttribute("aria-pressed", String(button.dataset.state === this.state))
        })
        const query = new URLSearchParams({ state: this.state })
        this.sortTarget.hidden = !["pending", "all"].includes(this.state)
        if (!this.sortTarget.hidden && this.sortTarget.value === "newest") query.set("sort", "newest")
        if (this.kindTarget.value) query.set("kind", this.kindTarget.value)
        if (this.attentionTopicId) query.set("topic_id", this.attentionTopicId)
        const path = this.attentionTopicId ? `/creatives/${this.inboxIdValue}/comments` : this.urlValue
        const src = `${path}?${query}`
        if (this.listTarget.getAttribute("src") === src) this.listTarget.reload()
        else this.listTarget.setAttribute("src", src)
    }

    // Turbo waits two paints before frame-load. Format the inserted messages
    // in the same render pass so raw Markdown never flashes on screen.
    beforeFrameRender({ detail }) {
        const render = detail.render
        detail.render = (target, incoming) => {
            render(target, incoming)
            this.formatFrame(target)
        }
    }

    formatFrame(target) {
        renderMarkdownInContainer(target)
        if (target === this.listTarget) {
            this.reads?.stop()
            this.reads = null
        }
        if (this.isOpen && window.IntersectionObserver && target.querySelector(".inbox-notice.unread")) {
            this.reads ||= new NoticeReads(this.listTarget, `${this.urlValue}/read_visible`)
            this.reads.observe(target)
        }
        if (target !== this.listTarget) return
        const rows = this.listTarget.querySelector("[data-attention-count]")
        if (rows) this.showCount(Number(rows.dataset.attentionCount))
        this.listTarget.scrollTop = 0
    }

    // The server replaces the navigation badge whenever an attention changes
    // (a new request, a decision made elsewhere). Follow it: same count on the
    // chip, and a fresh list unless a reply is being written.
    badgeStreamed(stream) {
        if (!this.available) return
        const target = stream?.getAttribute?.("target")
        const ordinary = target === "desktop-inbox-badge" && this.state === "all"
        if (target !== BADGE_ID && !ordinary) return

        const badge = stream.querySelector("template")?.content.querySelector("[data-count]")
        // Presence and reconnects also replay unchanged snapshots. Do not
        // restart pagination while a reader is scrolling through the list.
        const previous = document.getElementById(target)?.dataset.count
        if (badge && !badge.dataset.changedId && previous === badge.dataset.count) return
        if (ordinary && (Number(badge?.dataset.count) < Number(previous) || this.selectedNotices.length)) return
        if (!ordinary && badge) this.showCount(Number(badge.dataset.count))
        if (!this.isOpen || this.replying) return

        if (this.removeSettledRow(badge)) return
        clearTimeout(this.refreshTimer)
        this.refreshTimer = setTimeout(() => {
            if (this.isOpen && !this.replying) this.listTarget.reload()
        }, 150)
    }

    removeSettledRow(badge) {
        // A notice leaving this filter can be removed without disturbing the
        // scroll position or invalidating the next keyset cursor.
        if (badge?.dataset.changedId && badge.dataset.changedState !== (this.state === "all" ? "pending" : this.state)) {
            this.listTarget.querySelector(`[data-attention-id="${badge.dataset.changedId}"]`)?.remove()
            return this.listTarget.querySelector(".attention-item") && !this.listTarget.querySelector("turbo-frame[busy]") &&
                !this.listTarget.hasAttribute("busy")
        }
        return false
    }

    // --- The count on the chip

    async refreshCount() {
        try {
            const response = await fetch(`${this.urlValue}/count`, { headers: { Accept: "application/json" } })
            if (!response.ok) return 0
            const { count } = await response.json()
            this.showCount(count)
            return count
        } catch {
            return 0
        }
    }

    showCount(count) {
        const text = count > 0 ? String(count) : ""
        this.countTarget.textContent = text
        this.countTarget.hidden = !text
        this.pendingCountTarget.textContent = text
    }

    // --- Row actions

    showSnoozeOptions({ currentTarget }) {
        if (!currentTarget.open) return

        const menu = currentTarget.querySelector(".attention-snooze-menu")
        const list = this.listTarget.getBoundingClientRect()
        const trigger = currentTarget.getBoundingClientRect()
        const gap = 4
        const below = Math.min(list.bottom, window.innerHeight) - trigger.bottom - gap
        const above = trigger.top - Math.max(list.top, 0) - gap

        // Measure unconstrained height again when reopening after a scroll.
        menu.style.maxHeight = ""
        menu.style.maxWidth = `${list.right - list.left}px`
        const { height, width } = menu.getBoundingClientRect()
        const openAbove = height > below && above > below
        menu.classList.toggle("opens-above", openAbove)
        menu.style.maxHeight = `${Math.max(0, openAbove ? above : below)}px`
        menu.style.right = `${Math.min(0, trigger.right - list.left - width)}px`
    }

    get selectedNotices() {
        return this.listTarget.querySelectorAll(".inbox-notice .comment-select-checkbox:checked")
    }

    noticeSelection(event) {
        if (!event.target.matches(".inbox-notice .comment-select-checkbox")) return
        event.target.closest(".comment-item")?.classList.toggle("selected-for-move", event.target.checked)
        const button = this.listTarget.querySelector('[data-attention-action="delete"]')
        const count = this.selectedNotices.length
        button.hidden = !count
        button.querySelector("span").textContent = `(${count})`
    }

    async deleteNotices(button) {
        const ids = Array.from(this.selectedNotices, box => box.value)
        if (!ids.length || !await confirmDialog(this.element.dataset.batchDeleteConfirmText, { danger: true })) return
        if (!button.isConnected) return
        button.disabled = true
        try {
            while (ids.length) {
                const response = await csrfFetch(`/creatives/${this.inboxIdValue}/comments/batch_destroy`, {
                    method: "DELETE", headers: { "Content-Type": "application/json" },
                    body: JSON.stringify({ comment_ids: ids.splice(0, 100) }),
                })
                if (!response.ok) throw new Error(await responseError(response, this.failedTextValue))
            }
        } catch (error) {
            alertDialog(error.message || this.failedTextValue)
        } finally {
            button.disabled = false
            if (this.isOpen && button.isConnected) this.load()
        }
    }

    act(event) {
        if (event.target.closest(".inbox-notice")) toggleSelectionFromMessage(event, event.target)
        const button = event.target.closest("[data-attention-action]")
        if (!button) return

        const row = button.closest(".attention-item, .inbox-notice")
        if (button.dataset.attentionAction === "delete") return this.deleteNotices(button)
        if (button.dataset.attentionAction === "read") {
            return this.request("/comment_read_pointers/update", "POST", button, {
                creative_id: this.inboxIdValue,
                topic_watermarks: { [button.dataset.topicId]: button.dataset.lastId },
            })
        }
        if (button.dataset.attentionAction === "reply") this.startReply(button, row)
        else this.request(button.dataset.url, button.dataset.attentionAction === "decide" ? "POST" : "PATCH", button)
    }

    // A reply is written in the chat composer, addressed to the row's notification.
    startReply(button, row) {
        const author = row.querySelector(".comment-byline strong")?.textContent.trim() || ""
        const text = row.querySelector(".comment-content")?.textContent.trim().slice(0, 80) || ""
        const started = beginAttentionReply(this.composer, {
            alarmId: button.dataset.alarmId,
            topicId: button.dataset.topicId,
            label: `↩ ${author} · ${text}`,
            placeholder: this.replyPlaceholderValue,
        })
        if (started) this.element.classList.add(REPLYING)
    }

    cancelReply() {
        if (!this.replying) return

        this.element.classList.remove(REPLYING)
        endAttentionReply(this.composer)
    }

    // The composer went back to the selected topic. A reply that was sent
    // settled its row, so the list is read again.
    replyEnded({ sent }) {
        this.element.classList.remove(REPLYING)
        if (sent) this.load()
    }

    async request(url, method, button, payload) {
        button.disabled = true
        try {
            const reason = method === "POST" ? button.closest(".attention-item")?.querySelector("[data-approval-reason]")?.value : undefined
            const response = await csrfFetch(url, {
                method,
                headers: { "Content-Type": "application/json", Accept: "text/html, application/json" },
                body: JSON.stringify(payload || { reason, request_id: button.dataset.requestId }),
            })
            if (!response.ok) throw new Error(await responseError(response, this.failedTextValue))
            this.load()
        } catch (error) {
            alertDialog(error.message || this.failedTextValue)
        } finally {
            button.disabled = false
        }
    }
}
