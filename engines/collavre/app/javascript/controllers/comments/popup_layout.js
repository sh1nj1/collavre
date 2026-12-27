import { openAllItems } from './creative_chat_navigation'
import { canStartDismissSwipe } from './popup_swipe'

export const SIZE_STORAGE_KEY = 'commentsPopupSize'

export function showPopup(owner, { trackHistory = true } = {}) {
  owner.element.style.display = 'flex'
  if (trackHistory) owner.mobileHistory.open()
  if (owner.isDocked()) {
    owner.element.classList.add('docked')
    owner.syncDockedUI()
  } else if (owner.isMobile()) {
    owner.element.classList.add('open')
  }
  owner._syncWakeLock()
}

export function handleDockedMediaChange(owner, event) {
  if (event.matches) {
    if (owner.mobileFullscreen) owner._exitFullscreenState()
    owner.mobileHistory.close()
    owner.enterDockedMode()
  } else {
    owner.element.classList.remove('docked', 'docked-collapsed')
    owner.syncDockedUI()
    owner.close()
  }
}

// Only a chat chosen on top of the root document can be deselected.
// Inside a creative the dock is its own chat and the control still collapses it.
function returnsToMain(owner) {
  const el = owner.element
  return el.dataset.inboxMainId && !el.hasAttribute('data-all-items') &&
    document.getElementById('workspace-navigation-state-root')
}

export function toggleDocked(owner) {
  if (!owner.isDocked()) return

  if (owner.element.classList.contains('docked-collapsed')) {
    owner.expandDocked()
    return
  }

  if (returnsToMain(owner) && openAllItems(owner)) return

  owner.element.classList.add('docked-collapsed')
  owner.syncDockedUI()
  owner._syncWakeLock()
}

export function expandDocked(owner, { scrollToBottom = true } = {}) {
  if (!owner.isDocked()) return
  if (!owner.element.classList.contains('docked-collapsed')) return

  owner.element.classList.remove('docked-collapsed')
  owner.syncDockedUI()
  owner._syncWakeLock()
  if (scrollToBottom) requestAnimationFrame(() => owner.listController?.scrollToBottom())
}

export function syncDockedUI(owner) {
  if (!owner.hasCloseButtonTarget) return

  if (!owner.isDocked()) {
    const label = owner.element.dataset.closeLabel || ''
    owner.closeIconTarget.style.display = ''
    owner.expandDockedIconTarget.style.display = 'none'
    owner.closeButtonTarget.setAttribute('aria-label', label)
    owner.closeButtonTarget.title = label
    return
  }

  const collapsed = owner.element.classList.contains('docked-collapsed')
  const label = collapsed
    ? (owner.element.dataset.expandDockedLabel || '')
    : (returnsToMain(owner) ? owner.element.dataset.returnToMainLabel : owner.element.dataset.collapseDockedLabel || '')
  owner.closeIconTarget.style.display = collapsed ? 'none' : ''
  owner.expandDockedIconTarget.style.display = collapsed ? '' : 'none'
  owner.closeButtonTarget.setAttribute('aria-label', label)
  owner.closeButtonTarget.title = label
}

export function updatePosition(owner) {
  // The keyboard fit shortens the popup; placing it now would keep the wrong top after the keyboard closes.
  if (owner.element.hasAttribute('data-keyboard-open')) return
  if (owner.isDocked() || owner.isFullscreen() || !owner.currentButton || owner.isMobile() || owner.element.dataset.resized === 'true') return
  const rect = owner.currentButton.getBoundingClientRect()
  const popupWidth = owner.element.offsetWidth
  const popupHeight = owner.element.offsetHeight
  const gap = 8

  let top = rect.bottom + 4
  const bottom = top + popupHeight
  if (bottom > window.innerHeight) {
    top = Math.max(4, window.innerHeight - popupHeight - 4)
  }
  owner.element.style.top = `${top}px`

  // If there's enough space to the right of the button, align popup to the right
  // so the creative list on the left remains visible
  const spaceRight = window.innerWidth - rect.right - gap
  if (spaceRight >= popupWidth) {
    owner.element.style.left = `${rect.right + gap}px`
    owner.element.style.right = ''
  } else {
    owner.element.style.right = `${window.innerWidth - rect.right + 24}px`
    owner.element.style.left = ''
  }
}

export function startResize(owner, event, direction) {
  if (owner.isDocked()) return

  event.preventDefault()
  const rect = owner.element.getBoundingClientRect()
  owner.resizeStartX = event.clientX
  owner.resizeStartY = event.clientY
  owner.startWidth = rect.width
  owner.startHeight = rect.height
  owner.startLeft = rect.left
  owner.startTop = rect.top
  owner.startBottom = owner.startTop + owner.startHeight
  owner.element.style.left = `${owner.startLeft}px`
  owner.element.style.right = ''
  owner.resizing = direction
  owner.element.dataset.resized = 'true'
  window.addEventListener('mousemove', owner.handleResizeMove)
  window.addEventListener('mouseup', owner.handleResizeStop)
}

export function handleResizeMove(owner, event) {
  if (!owner.resizing) return
  const dx = event.clientX - owner.resizeStartX
  const dy = event.clientY - owner.resizeStartY

  let newWidth = owner.startWidth
  let newLeft = owner.startLeft

  if (owner.resizing === 'left') {
    newWidth = Math.max(200, owner.startWidth - dx)
    newLeft = owner.startLeft + dx
    if (newWidth === 200) newLeft = owner.startLeft + (owner.startWidth - 200)
    owner.element.style.left = `${newLeft}px`
  } else if (owner.resizing === 'right') {
    newWidth = Math.max(200, owner.startWidth + dx)
  }

  owner.element.style.width = `${newWidth}px`

  let newTop = owner.startTop + dy
  let newHeight = owner.startBottom - newTop
  if (newHeight < 200) {
    newHeight = 200
    newTop = owner.startBottom - 200
  }

  owner.element.style.top = `${newTop}px`
  owner.element.style.height = `${newHeight}px`
}

export function handleResizeStop(owner) {
  if (owner.resizing) {
    window.localStorage.setItem(
      SIZE_STORAGE_KEY,
      JSON.stringify({ width: owner.element.style.width, height: owner.element.style.height })
    )
  }
  owner.resizing = null
  window.removeEventListener('mousemove', owner.handleResizeMove)
  window.removeEventListener('mouseup', owner.handleResizeStop)
}

export function handleTouchStart(owner, event) {
  owner.touchStartY = null
  if (!owner.isMobile() || event.touches.length !== 1) return

  if (!canStartDismissSwipe(owner, event.target)) return
  if (document.getElementById('share-creative-modal')?.style.display === 'flex') return

  owner.touchStartY = event.touches[0].clientY
}

export function handleTouchEnd(owner, event) {
  if (owner.touchStartY === null) return
  const diffY = event.changedTouches[0].clientY - owner.touchStartY
  if (diffY > 50) {
    owner.close()
  }
  owner.touchStartY = null
}

export function handleCloseButtonTouchStart(owner, event) {
  event.preventDefault()
}

export function handleCloseButtonTouchEnd(owner, event) {
  event.preventDefault()
  owner.close()
}
