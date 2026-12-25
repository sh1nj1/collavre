export function isMobileChat() {
  return window.innerWidth <= 600
}

// Landscape phones still need keyboard handling when using the regular popup.
export function needsKeyboardFit() {
  return isMobileChat() || (window.innerWidth <= 960 && window.innerHeight <= 500)
}

export function dockedMediaQuery() {
  if (typeof window.matchMedia === 'function') {
    return window.matchMedia('(min-width: 768px)')
  }
  return {
    matches: window.innerWidth >= 768,
    addEventListener() {},
    removeEventListener() {},
  }
}

export function fitToKeyboard(element) {
  let inset = 0
  const viewport = window.visualViewport
  if (viewport) {
    element.style.setProperty('--chat-visible-height', `${viewport.height}px`)
    element.style.setProperty('--chat-visible-top', `${viewport.offsetTop}px`)
    inset = Math.max(0, window.innerHeight - (viewport.height + viewport.offsetTop))
  }
  element.style.bottom = `${inset}px`
  element.style.maxHeight = inset > 0 ? `${window.innerHeight - inset}px` : ''
}

export function clearKeyboardFit(element) {
  element.style.removeProperty('--chat-visible-height')
  element.style.removeProperty('--chat-visible-top')
  element.style.bottom = ''
}
