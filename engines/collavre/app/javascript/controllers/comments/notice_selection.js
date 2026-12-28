import { responseError } from "../../lib/api/response_error"
import csrfFetch from "../../lib/api/csrf_fetch"
import { alertDialog, confirmDialog } from "../../lib/utils/dialog"

export function selectedNotices(pane) {
    return pane.listTarget.querySelectorAll(".inbox-notice .comment-select-checkbox:checked")
}

export function noticeSelection(pane, event) {
    if (!event.target.matches(".inbox-notice .comment-select-checkbox")) return
    event.target.closest(".comment-item")?.classList.toggle("selected-for-move", event.target.checked)
    const button = pane.listTarget.querySelector('[data-attention-action="delete"]')
    const count = selectedNotices(pane).length
    button.hidden = !count
    button.querySelector("span").textContent = `(${count})`
}

export async function deleteNotices(pane, button) {
    const ids = Array.from(selectedNotices(pane), box => box.value)
    if (!ids.length || !await confirmDialog(pane.element.dataset.batchDeleteConfirmText, { danger: true })) return
    if (!button.isConnected) return
    button.disabled = true
    try {
        while (ids.length) {
            const response = await csrfFetch(`/creatives/${pane.inboxIdValue}/comments/batch_destroy`, {
                method: "DELETE", headers: { "Content-Type": "application/json" },
                body: JSON.stringify({ comment_ids: ids.splice(0, 100) }),
            })
            if (!response.ok) throw new Error(await responseError(response, pane.failedTextValue))
        }
    } catch (error) {
        alertDialog(error.message || pane.failedTextValue)
    } finally {
        button.disabled = false
        if (pane.isOpen && button.isConnected) pane.load()
    }
}
