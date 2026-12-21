// A partially translated document can still offer a retry.
export function updateTranslationToggle(button, { translated, originalLabel, translationLabel, retry = false }) {
  const label = translated && !retry ? originalLabel : translationLabel
  button.textContent = label
  button.title = label
  button.setAttribute('aria-label', label)
  button.setAttribute('aria-pressed', String(translated))
}
