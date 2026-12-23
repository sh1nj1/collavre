import { Controller } from "@hotwired/stimulus"
import csrfFetch from "collavre/lib/api/csrf_fetch"

// Broadcasts stay reader-neutral. Share one pending lookup across all messages
// in a chat. Readers without overrides need no extra requests.
export default class extends Controller {
  static values = { enabled: { type: Boolean, default: true }, publicOnly: Boolean, scoped: Boolean }

  connect() {
    this.preferences = new Map()
    this.refresh = () => {
      this.scopedValue = true
      this.preferences.clear()
      this.hydrate()
    }
    document.addEventListener('chat-preference:changed', this.refresh)
    this.observer = new MutationObserver(records => {
      for (const record of records) {
        for (const node of record.addedNodes) {
          if (node.nodeType === Node.ELEMENT_NODE && document.body.contains(node)) this.hydrate(node)
        }
      }
    })
    this.observer.observe(document.body, { childList: true, subtree: true })
    this.hydrate()
  }

  disconnect() {
    document.removeEventListener('chat-preference:changed', this.refresh)
    this.preferences.clear()
    this.observer.disconnect()
  }

  hydrate(root = document) {
    const selector = 'template[data-comment-translation-template]'
    const templates = root.matches?.(selector) ? [root] : root.querySelectorAll(selector)
    templates.forEach(template => this.applyPreference(template))
  }

  async applyPreference(template) {
    const gated = template.hasAttribute('data-comment-translation-reader-gated')
    const url = template.dataset.chatPreferenceUrl
    let enabled = this.enabledValue || (this.publicOnlyValue && !gated)
    if (gated && this.scopedValue && url && !this.publicOnlyValue) {
      if (!this.preferences.has(url)) this.preferences.set(url, this.lookup(url))
      const pending = this.preferences.get(url)
      enabled = await pending
      if (!template.isConnected || this.preferences.get(url) !== pending) return
      if (enabled == null) {
        // A later message can retry a transient failure.
        queueMicrotask(() => {
          if (this.preferences.get(url) === pending) this.preferences.delete(url)
        })
      }
    }

    const mounted = template.nextElementSibling
    if (mounted?.matches('[data-controller="comment-translation"]')) {
      if (!enabled) mounted.remove()
    } else if (enabled) {
      const fragment = template.content.cloneNode(true)
      fragment.firstElementChild.setAttribute('data-controller', 'comment-translation')
      template.after(fragment)
    }
  }

  async lookup(url) {
    try {
      const response = await csrfFetch(url, { headers: { Accept: 'application/json' } })
      if (response.ok) return (await response.json()).enabled
    } catch {
      // Keep the original visible when the preference cannot be verified.
    }
    return null
  }
}
