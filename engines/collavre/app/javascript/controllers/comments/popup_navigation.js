import { openAllItems } from './creative_chat_navigation'
import chatHistory from '../../lib/chat_history'

const LONG_PRESS_MS = 500

// ── Chat Navigation ───────────────────────────────────────────────

export function navigateBack(owner) {
  if (owner._longPressTriggered) {
    owner._longPressTriggered = false
    return
  }
  const entry = chatHistory.prev()
  if (!entry) return
  owner._navigateToEntry(entry, 'back')
}

export function navigateForward(owner) {
  const entry = chatHistory.next()
  if (!entry) return
  owner._navigateToEntry(entry, 'forward')
}

export function showRecentChats(owner, event) {
  event.preventDefault()
  const list = chatHistory.recentList().filter(entry => !entry.isCurrent)
  if (list.length === 0) return

  if (!owner.hasNavDropdownTarget) return
  const dropdown = owner.navDropdownTarget
  dropdown.replaceChildren()

  list.forEach((entry) => {
    const item = document.createElement('div')
    item.className = 'chat-nav-dropdown-item'

    const label = document.createElement('button')
    label.type = 'button'
    label.className = 'chat-nav-dropdown-label'
    label.textContent = entry.snippet || `Creative #${entry.creativeId}`
    label.addEventListener('click', () => {
      owner._hideNavDropdown()
      const target = chatHistory.goTo(entry.index)
      if (target) owner._navigateToEntry(target)
    })
    item.appendChild(label)

    const removeBtn = document.createElement('button')
    removeBtn.type = 'button'
    removeBtn.className = 'chat-nav-dropdown-remove'
    removeBtn.textContent = '×'
    removeBtn.title = owner._i18n('remove_from_history')
    removeBtn.addEventListener('click', (e) => {
      e.stopPropagation()
      chatHistory.remove(entry.creativeId)
      owner._updateNavButtons()
      // Re-render dropdown if still enough items
      const remaining = chatHistory.recentList().filter(e => !e.isCurrent)
      if (remaining.length > 0) {
        owner.showRecentChats(new Event('contextmenu', { bubbles: true }))
      } else {
        owner._hideNavDropdown()
      }
    })
    item.appendChild(removeBtn)

    dropdown.appendChild(item)
  })

  dropdown.style.display = 'block'

  // Close dropdown on outside click (deferred to avoid immediate trigger)
  requestAnimationFrame(() => {
    document.addEventListener('click', owner.handleDropdownOutsideClick)
  })
}

export function handleDropdownOutsideClick(owner, event) {
  if (owner.hasNavContainerTarget && !owner.navContainerTarget.contains(event.target)) {
    owner._hideNavDropdown()
  }
}

export async function _navigateToEntry(owner, entry, direction = 'forward') {
  owner._isNavigating = true
  try {
    // Try to find the button for this creative in the tree
    const row = document.querySelector(`creative-tree-row[creative-id="${entry.creativeId}"]`)
    const button = row?.querySelector('[name="show-comments-btn"]')

    if (entry.allItems) {
      await openAllItems(owner)
    } else if (button) {
      await owner.open(button, { creativeId: entry.creativeId })
    } else {
      // Creative not in current view — open directly via openForCreative
      owner.element.dataset.creativeId = entry.creativeId
      owner.element.dataset.canComment = entry.canComment ? 'true' : 'false'
      owner.element.dataset.creativeSnippet = entry.snippet || ''
      await owner.openForCreative()
    }
  } catch (error) {
    // Creative likely deleted (404) — remove from history and skip to next
    console.warn(`[chat-nav] Failed to open creative ${entry.creativeId}, removing from history:`, error)
    chatHistory.remove(entry.creativeId)
    owner._updateNavButtons()

    if (chatHistory.canNavigate()) {
      owner._isNavigating = false
      const next = direction === 'back' ? chatHistory.prev() : chatHistory.next()
      if (next) return owner._navigateToEntry(next, direction)
    }
  } finally {
    owner._isNavigating = false
  }
}

export function _updateNavButtons(owner) {
  if (owner.hasNavBackTarget) {
    owner.navBackTarget.disabled = !chatHistory.canNavigate()
  }
}

export function _setupNavLongPress(owner) {
  const setupBtn = (btn) => {
    if (!btn) return
    btn.addEventListener('mousedown', () => {
      owner._longPressTriggered = false
      owner._clearLongPressTimer()
      owner._longPressTimer = setTimeout(() => {
        owner._longPressTriggered = true
        owner.showRecentChats(new MouseEvent('contextmenu', { bubbles: true }))
      }, LONG_PRESS_MS)
    })
    btn.addEventListener('mouseup', () => owner._clearLongPressTimer())
    btn.addEventListener('mouseleave', () => owner._clearLongPressTimer())
    // Touch long press
    btn.addEventListener('touchstart', () => {
      owner._longPressTriggered = false
      owner._clearLongPressTimer()
      owner._longPressTimer = setTimeout(() => {
        owner._longPressTriggered = true
        owner.showRecentChats(new Event('contextmenu', { bubbles: true }))
      }, LONG_PRESS_MS)
    }, { passive: true })
    btn.addEventListener('touchend', () => owner._clearLongPressTimer())
    btn.addEventListener('touchcancel', () => owner._clearLongPressTimer())
  }
  if (owner.hasNavBackTarget) setupBtn(owner.navBackTarget)
}

export function _clearLongPressTimer(owner) {
  if (owner._longPressTimer) {
    clearTimeout(owner._longPressTimer)
    owner._longPressTimer = null
  }
}

export function _i18n(owner, key) {
  const translations = {
    remove_from_history: owner.element.dataset.removeFromHistoryLabel || 'Remove from history'
  }
  return translations[key] || key
}

export function _hideNavDropdown(owner) {
  document.removeEventListener('click', owner.handleDropdownOutsideClick)
  if (owner.hasNavDropdownTarget) {
    owner.navDropdownTarget.style.display = 'none'
    owner.navDropdownTarget.replaceChildren()
  }
}
