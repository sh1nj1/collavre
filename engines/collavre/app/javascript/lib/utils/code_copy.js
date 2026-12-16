import { copyTextToClipboard } from '../../utils/clipboard'

// Turbo snapshots clone the markup but leave event listeners behind.
const boundCode = new WeakMap()

function bindCopy(button, code) {
  const label = button.getAttribute('aria-label')
  button.title = label
  let timer
  button.addEventListener('click', async (event) => {
    event.stopPropagation()
    const source = code.cloneNode(true)
    source.querySelector('.streaming-cursor')?.remove()
    try {
      await copyTextToClipboard(source.textContent)
      button.dataset.state = 'copied'
      button.title = button.dataset.copiedLabel
    } catch {
      button.dataset.state = 'failed'
      button.title = button.dataset.failedLabel
    }
    button.setAttribute('aria-label', button.title)
    clearTimeout(timer)
    timer = setTimeout(() => {
      delete button.dataset.state
      button.title = label
      button.setAttribute('aria-label', label)
    }, 2000)
  })
}

export function addCodeCopyButtons(container, selector = 'pre > code') {
  const template = document.getElementById('code-copy-template')
  if (!template) return
  container.querySelectorAll(selector).forEach((code) => {
    const pre = code.parentElement
    if (code.isContentEditable) return
    const existing = pre.querySelector(':scope > .code-copy-button')
    if (existing && boundCode.get(existing) === code) return
    existing?.remove()
    const button = template.content.firstElementChild.cloneNode(true)
    bindCopy(button, code)
    boundCode.set(button, code)
    pre.append(button)
  })
}
