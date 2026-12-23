import { alertDialog } from "./utils/dialog"

export function showShareMessage(text, type) {
    if (!text) return
    const modal = document.getElementById("share-creative-modal")
    if (!modal) return

    const existing = modal.querySelector(".share-modal-message")
    if (existing) existing.remove()

    const msg = document.createElement("div")
    msg.className = `share-modal-message share-modal-message-${type}`
    msg.textContent = text

    const title = modal.querySelector("h2")
    if (title) {
      title.insertAdjacentElement("afterend", msg)
    } else {
      modal.querySelector(".popup-box")?.prepend(msg)
    }

    setTimeout(() => msg.remove(), 4000)
}

export function initializePublicLink() {
    const copyBtn = document.getElementById("share-public-link-copy")
    const urlInput = document.getElementById("share-public-url")
    if (!copyBtn || !urlInput) return

    copyBtn.onclick = () => copyLink(urlInput.value, copyBtn.dataset.copiedMessage)
}

function copyLink(url, message) {
    const copy = window.Plan42?.copyTextToClipboard
    const result = copy ? copy(url) : navigator.clipboard?.writeText?.(url)
    result?.then(() => showShareMessage(message, "success"))
}

export function initializeInviteLink(refresh) {
    const inviteLinkBtn = document.getElementById("creative-invite-link")
    if (!inviteLinkBtn) return

    inviteLinkBtn.onclick = () => {
      const creativeId = inviteLinkBtn.dataset.creativeId
      const permissionSelect = document.getElementById("share-permission")
      const permission = permissionSelect ? permissionSelect.value : "read"
      const permissionLabel = permissionSelect ? permissionSelect.options[permissionSelect.selectedIndex].text : ""
      const noAccessMessage = inviteLinkBtn.dataset.noAccessMessage
      const copiedTemplate = inviteLinkBtn.dataset.copiedTemplate

      if (permission === "no_access") {
        alertDialog(noAccessMessage)
        return
      }

      const emailInput = document.getElementById("share-user-email")
      const email = emailInput ? emailInput.value.trim() : ""

      fetch("/invite", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content
        },
        body: JSON.stringify({ creative_id: creativeId, permission, email: email || undefined })
      })
        .then(r => {
          if (!r.ok) throw new Error(`Invite request failed: ${r.status}`)
          return r.json()
        })
        .then(data => {
          if (!data.url) throw new Error("Invite response has no link")
          copyLink(data.url, copiedTemplate.replace("__PERMISSION__", permissionLabel))
          refresh()
        })
        .catch(err => {
          console.error("Failed to create invite link", err)
          showShareMessage(document.getElementById("share-creative-modal")?.dataset.errorMessage, "error")
        })
    }
}
