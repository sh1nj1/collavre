import { Controller } from '@hotwired/stimulus'
import CommonPopup, { elementAnchor } from '../lib/common_popup'
import { escapeHtmlText, escapeHtmlDoubleQuoted } from '../lib/html_escape'

export default class extends Controller {
    static targets = ['input']
    static values = {
        creativeId: String,
        scope: String
    }

    connect() {
        this.popupElement = document.getElementById('share-user-suggestions')
        if (this.popupElement) {
            this.popup = new CommonPopup(this.popupElement, {
                onSelect: this.select.bind(this),
                renderItem: this.renderItem.bind(this)
            })
        }

        // Bind handleKey so we can remove it on disconnect if needed, 
        // although Stimulus handles controller instance methods well.
        // However, since we might need to pass it to other listeners:
        this.handleKey = this.handleKey.bind(this)
    }

    disconnect() {
        clearTimeout(this.timeout)
        this.popup?.hide()
        this.popup = null
    }

    async input() {
        const query = this.inputTarget.value.trim()
        // Any answer still on its way is for an older query.
        clearTimeout(this.timeout)
        const token = this.searchToken = (this.searchToken || 0) + 1
        // Allow empty query if scope is present (contacts), otherwise require 1 char
        if (!this.scopeValue && query.length < 1) {
            this.popup?.hide()
            return
        }

        // Basic debounce
        this.timeout = setTimeout(() => this.search(query, token), 300)
    }

    focus() {
        // Trigger search immediately on focus to show default list (e.g. contacts)
        this.input()
    }

    async search(query, token) {
        try {
            let url = `/users/search?q=${encodeURIComponent(query)}&limit=20`
            if (this.creativeIdValue) {
                url += `&creative_id=${this.creativeIdValue}`
            }
            if (this.scopeValue) {
                url += `&scope=${this.scopeValue}`
            }
            const response = await fetch(url, {
                headers: {
                    'Accept': 'application/json',
                    'X-Requested-With': 'XMLHttpRequest'
                }
            })

            if (!response.ok) return

            const users = await response.json()
            if (token !== this.searchToken) return
            const items = users.map(user => ({
                value: user.email,
                label: user.name || user.email, // fallback
                user: user
            }))

            if (items.length > 0) {
                this.popup?.setItems(items)
                this.popup?.showAt(elementAnchor(this.inputTarget))
            } else {
                this.popup?.hide()
            }
        } catch (error) {
            console.error('Error searching users:', error)
        }
    }

    select(item) {
        this.inputTarget.value = item.value
        this.inputTarget.dispatchEvent(new Event('blur')) // Trigger validation if any
        this.popup?.hide()
    }

    handleKey(event) {
        this.popup?.handleKey(event)
    }

    renderItem(item) {
        const user = item.user
        const avatarUrl = user.avatar_url // if available, or we might need a placeholder
        // Safe guard avatar if not present. CommonPopup sends innerHTML, so we return a string.
        // label/value are a display name and an email, both user-supplied; the avatar URL sits
        // in a double-quoted attribute, so it needs the attribute escaper rather than the text one.

        return `
      <div style="display: flex; align-items: center; gap: 8px; padding: 4px 8px;">
        ${avatarUrl ? `<img src="${escapeHtmlDoubleQuoted(String(avatarUrl))}" class="avatar size-20" style="width:20px;height:20px;border-radius:50%;">` : ''}
        <div style="display: flex; flex-direction: column;">
          <span style="font-weight: 500;">${escapeHtmlText(String(item.label ?? ''))}</span>
          <span style="font-size: 0.85em; color: #666;">${escapeHtmlText(String(item.value ?? ''))}</span>
        </div>
      </div>
    `
    }
}
