import { Controller } from '@hotwired/stimulus'

const HINT_DURATION_MS = 1500

// Touch screens have no hover, so tapping an icon-only composer action briefly
// shows its title. The tap still performs the action.
export default class extends Controller {
  disconnect() {
    this.clear()
  }

  show(event) {
    const action = event.target.closest('.composer-action')
    if (!action) return
    this.clear()
    if (action.querySelector('.composer-action-label').getClientRects().length) return

    this.hintedAction = action
    action.dataset.hint = action.title
    this.timer = setTimeout(() => this.clear(), HINT_DURATION_MS)
  }

  clear() {
    clearTimeout(this.timer)
    this.hintedAction?.removeAttribute('data-hint')
    this.hintedAction = null
  }
}
