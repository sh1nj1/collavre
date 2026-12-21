export function agentActionButton(label, action) {
  const button = document.createElement("button")
  button.type = "button"
  button.className = "btn btn-sm btn-secondary"
  button.textContent = label
  button.dataset.action = action
  return button
}
