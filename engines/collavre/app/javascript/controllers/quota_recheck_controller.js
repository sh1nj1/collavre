import { Controller } from '@hotwired/stimulus'
import csrfFetch from '../lib/api/csrf_fetch'

export default class extends Controller {
  disconnect() {
    clearTimeout(this.timer)
  }

  async check(event) {
    event.stopPropagation()
    const button = this.element
    if (button.disabled) return

    const labels = button.dataset
    const original = button.textContent
    button.disabled = true
    button.textContent = labels.checking
    let delay = 30000
    try {
      const response = await csrfFetch(`/tasks/${labels.taskId}/recheck_quota`, { method: 'POST' })
      if (response.status === 429) button.textContent = labels.cooldown
      else if (response.status !== 202) throw new Error('Quota recheck rejected')
    } catch {
      button.textContent = labels.failed
      delay = 3000
    }
    if (!button.isConnected) return
    this.timer = setTimeout(() => {
      button.disabled = false
      button.textContent = original
    }, delay)
  }
}
