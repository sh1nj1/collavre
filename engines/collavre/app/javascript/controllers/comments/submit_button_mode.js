// @ts-check
// The send button keeps its icon and size in every composer mode; the mode is
// announced through the label and tooltip, and CSS swaps the icon for "add"
// and "edit".
/**
 * @param {HTMLElement} button
 * @param {'add' | 'edit' | 'send-review' | 'send-question' | 'inbox-reply' | 'resend' | null} mode
 * @param {string} [label]
 */
export function setSubmitMode(button, mode, label) {
  if (!mode) {
    delete button.dataset.submitMode
    if (button.dataset.sendLabel) button.setAttribute('aria-label', button.dataset.sendLabel)
    else button.removeAttribute('aria-label')
    button.removeAttribute('title')
    return
  }
  button.dataset.submitMode = mode
  button.setAttribute('aria-label', label ?? '')
  button.setAttribute('title', label ?? '')
}
