export function updatePermission(select, { classes = [], onFailure }) {
  const permission = select.value
  const originalClass = select.className
  select.className = select.className.replace(/org-chart-permission-\w+/g, "")
  select.classList.add("org-chart-permission-select", ...classes, `org-chart-permission-${permission}`)

  return fetch(select.dataset.updateUrl, {
    method: "PATCH",
    headers: {
      "Content-Type": "application/json",
      "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content,
      "Accept": "application/json"
    },
    body: JSON.stringify({ permission })
  }).then(response => {
    if (!response.ok) throw new Error("Failed")
    select.dataset.savedPermission = permission
  }).catch(() => {
    select.className = originalClass
    select.value = select.dataset.savedPermission ??
      (Array.from(select.options).find(option => option.defaultSelected) || select.options[0]).value
    onFailure()
  })
}
