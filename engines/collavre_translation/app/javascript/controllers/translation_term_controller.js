import { Controller } from '@hotwired/stimulus'

export default class extends Controller {
  static targets = ['list', 'row', 'template']

  connect() {
    this.refresh()
  }

  add() {
    this.listTarget.append(this.templateTarget.content.cloneNode(true))
    this.refresh()
    this.listTarget.lastElementChild.querySelector('input').focus()
  }

  remove(event) {
    if (this.rowTargets.length <= 2) return
    event.currentTarget.closest('.term-label').remove()
    this.refresh()
  }

  refresh() {
    const rows = this.rowTargets
    rows.forEach(row => { row.querySelector('button').disabled = rows.length <= 2 })
  }
}
