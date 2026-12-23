import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["email", "submit"]

  check() {
    const email = this.emailTarget.value
    if (!email) return
    return fetch(`/users/exists?email=${encodeURIComponent(email)}`)
      .then(r => (r.ok ? r.json() : null))
      .then(data => {
        if (!data || email !== this.emailTarget.value) return
        this.submitTarget.textContent = data.exists ? this.submitTarget.dataset.share : this.submitTarget.dataset.invite
      })
      .catch(error => console.error('Failed to look up the invited user', error))
  }
}
