import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { size: Number, warning: String }
  static targets = ["output"]

  connect() {
    this.update()
  }

  update() {
    const fields = this.element.form.elements
    // Solid Queue also needs a poller and a heartbeat connection.
    const required = fields.ai_worker_threads.valueAsNumber + 2
    const warn = fields.ai_worker_mode.value === "thread" && required > this.sizeValue
    this.outputTarget.hidden = !warn
    this.outputTarget.textContent = warn ? this.warningValue.replace("__REQUIRED__", required) : ""
  }
}
