// The send button keeps its icon and size in every composer mode; the mode is
// announced through the label and tooltip, and CSS swaps the icon for "add"
// and "edit".
export function setSubmitMode(button, mode, label) {
  if (!mode) {
    delete button.dataset.submitMode
    button.removeAttribute('aria-label')
    button.removeAttribute('title')
    return
  }
  button.dataset.submitMode = mode
  button.setAttribute('aria-label', label)
  button.setAttribute('title', label)
}
