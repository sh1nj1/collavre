// Intrinsic row heights are estimates. Drop containment before input or
// navigation so scroll restoration and editing always see real positions.
export function deferOffscreenRows(element, signal) {
  const listeners = new AbortController()
  const release = () => {
    listeners.abort()
    element.classList.remove('tree-first-paint')
  }
  element.classList.add('tree-first-paint')
  const options = { capture: true, passive: true, signal: listeners.signal }
  signal.addEventListener('abort', release, options)
  for (const type of ['wheel', 'touchstart', 'pointerdown', 'keydown', 'turbo:before-cache', 'turbo:before-visit']) {
    document.addEventListener(type, release, options)
  }
  requestAnimationFrame(() => requestAnimationFrame(() => {
    if (listeners.signal.aborted) return
    if (window.requestIdleCallback) window.requestIdleCallback(release, { timeout: 180 })
    else release()
  }))
}
