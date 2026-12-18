import { Controller } from "@hotwired/stimulus"

// Rough token estimate: about four Latin characters per token, and one token
// per character for everything else (Korean, CJK, emoji).
export function estimateTokens(text) {
  const ascii = text.replace(/[^\x00-\x7f]/g, "").length
  return Math.ceil(ascii / 4 + (text.length - ascii))
}

export default class extends Controller {
  static targets = ["input", "output"]
  static values = { template: String }

  connect() {
    this.update()
  }

  update() {
    const text = this.inputTarget.value
    this.outputTarget.textContent = this.templateValue
      .replace("__COUNT__", text.length)
      .replace("__TOKENS__", estimateTokens(text))
  }
}
