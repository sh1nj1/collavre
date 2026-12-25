const delays = [1000, 3000]

export function clearLoadRetry(owner) {
  const pending = owner.pendingLoadRetry
  if (!pending) return
  clearTimeout(pending.timer)
  pending.banner.remove()
  owner.pendingLoadRetry = null
}

export function showLoadError(owner, error, { firstPage, attempt, isCurrent }) {
  const list = owner.listTarget
  if (error.status === 401 || error.status === 403) list.replaceChildren()
  list.querySelector(':scope > .comments-loading')?.remove()
  const banner = document.createElement('div')
  banner.className = 'comments-load-banner'
  banner.setAttribute('role', 'status')
  const message = document.createElement('span')
  message.className = 'comments-list-error'
  const transient = error instanceof TypeError || error.status >= 500
  message.textContent = transient ? owner.element.dataset.loadFailed : error.message
  const button = document.createElement('button')
  button.type = 'button'
  button.textContent = owner.element.dataset.retryLoad
  banner.append(message, button)
  list.append(banner)

  const retry = (nextAttempt = 0) => {
    if (owner.pendingLoadRetry !== pending || !isCurrent() || button.disabled || owner.selection.size) return
    clearTimeout(pending.timer)
    button.disabled = true
    return owner.loadInitialComments({ firstPage, attempt: nextAttempt, retrying: true, keepPosition: true })
  }
  const pending = { banner, retry }
  owner.pendingLoadRetry = pending
  button.addEventListener('click', () => retry())
  if (transient && navigator.onLine && attempt < delays.length) {
    pending.timer = setTimeout(() => retry(attempt + 1), delays[attempt])
  }
}
