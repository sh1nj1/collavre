import { selectedNotices } from "./notice_selection"

const BADGE_ID = "desktop-inbox-attention-badge"

// The server replaces the navigation badge whenever an attention changes
// (a new request, a decision made elsewhere). Follow it: same count on the
// chip, and a fresh list unless a reply is being written.
export function badgeStreamed(pane, stream) {
    if (!pane.available) return
    const target = stream.getAttribute?.("target")
    const ordinary = target === "desktop-inbox-badge" && pane.state === "all"
    if (target !== BADGE_ID && !ordinary) return

    const badge = stream.querySelector("template")?.content.querySelector("[data-count]")
    if (skipRefresh(pane, target, badge, ordinary)) return
    if (!ordinary && badge) pane.showCount(Number(badge.dataset.count))
    scheduleRefresh(pane, badge)
}

function scheduleRefresh(pane, badge) {
    if (!pane.isOpen || pane.replying) return

    if (removeSettledRow(pane, badge)) return

    clearTimeout(pane.refreshTimer)
    pane.refreshTimer = setTimeout(() => {
        if (pane.isOpen && !pane.replying) pane.listTarget.reload()
    }, 150)
}

function removeSettledRow(pane, badge) {
    // A notice leaving this filter can be removed without disturbing the
    // scroll position or invalidating the next keyset cursor.
    if (badge?.dataset.changedId && badge.dataset.changedState !== (pane.state === "all" ? "pending" : pane.state)) {
        pane.listTarget.querySelector(`[data-attention-id="${badge.dataset.changedId}"]`)?.remove()
        return pane.listTarget.querySelector(".attention-item") && !pane.listTarget.querySelector("turbo-frame[busy]") &&
            !pane.listTarget.hasAttribute("busy")
    }
    return false
}

function skipRefresh(pane, target, badge, ordinary) {
    // Presence and reconnects also replay unchanged snapshots. Do not
    // restart pagination while a reader is scrolling through the list.
    const previous = document.getElementById(target)?.dataset.count
    if (badge && !badge.dataset.changedId && previous === badge.dataset.count) return true
    if (!ordinary) return false
    if (Number(badge?.dataset.count) < Number(previous)) return true
    // A refresh would drop the selection, so it waits until that is cleared.
    pane.refreshPending = selectedNotices(pane).length > 0
    return pane.refreshPending
}

export function refreshDeferred(pane) {
    if (pane.refreshPending && !selectedNotices(pane).length) scheduleRefresh(pane)
}
