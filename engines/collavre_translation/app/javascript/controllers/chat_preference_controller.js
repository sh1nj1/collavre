import { Controller } from '@hotwired/stimulus'
import csrfFetch from 'collavre/lib/api/csrf_fetch'
import { alertDialog } from 'collavre/lib/utils/dialog'

export default class extends Controller {
  static values = { url: String, error: String }

  connect() {
    this.saved = this.element.value
  }

  async save() {
    this.element.disabled = true
    try {
      const response = await csrfFetch(this.urlValue, {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
        body: JSON.stringify({ mode: this.element.value })
      })
      if (!response.ok || response.redirected) throw new Error()
      this.saved = this.element.value
      window.Turbo?.cache.clear()
      document.dispatchEvent(new Event('chat-preference:changed'))
    } catch {
      this.element.value = this.saved
      alertDialog(this.errorValue)
    } finally {
      this.element.disabled = false
    }
  }
}
