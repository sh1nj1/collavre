// @ts-check

// ── Screen Wake Lock ──────────────────────────────────────────────
// Prevent the device screen from dimming/locking while the chat popup
// is open.  The browser automatically releases the lock when the tab
// loses visibility, so we re-acquire it in handleVisibilityChange().

/**
 * @typedef {object} WakeLockHost
 * @property {HTMLElement} element
 * @property {() => boolean} isFullscreen
 * @property {() => boolean} isDocked
 * @property {() => boolean} _shouldHoldWakeLock
 * @property {() => Promise<void>} _requestWakeLock
 * @property {() => void} _releaseWakeLock
 * @property {WakeLockSentinel | null} _wakeLock
 * @property {Promise<WakeLockSentinel> | null} _wakeLockRequest
 */

/** @param {WakeLockHost} owner */
export function _shouldHoldWakeLock(owner) {
  if (owner.element.style.display !== 'flex') return false
  if (owner.isFullscreen()) return true
  if (!owner.isDocked()) return true
  // Merely landing on the workspace should not keep the display awake.
  if (owner.element.hasAttribute('data-all-items')) return false

  return Boolean(owner.element.dataset.creativeId) &&
    !owner.element.classList.contains('docked-collapsed')
}

/** @param {WakeLockHost} owner */
export function _syncWakeLock(owner) {
  if (owner._shouldHoldWakeLock()) {
    owner._requestWakeLock()
  } else {
    owner._releaseWakeLock()
  }
}

/** @param {WakeLockHost} owner */
export async function _requestWakeLock(owner) {
  if (
    !owner._shouldHoldWakeLock() ||
    !('wakeLock' in navigator) ||
    owner._wakeLock ||
    owner._wakeLockRequest
  ) return

  let request
  try {
    request = navigator.wakeLock.request('screen')
    owner._wakeLockRequest = request
    const wakeLock = await request
    if (owner._wakeLockRequest !== request) {
      wakeLock.release()
      return
    }

    owner._wakeLockRequest = null
    if (!owner._shouldHoldWakeLock()) {
      wakeLock.release()
      return
    }

    owner._wakeLock = wakeLock
    wakeLock.addEventListener('release', () => {
      if (owner._wakeLock === wakeLock) owner._wakeLock = null
    })
  } catch (err) {
    if (owner._wakeLockRequest === request) owner._wakeLockRequest = null
    // Wake lock request can fail (e.g. low battery, browser policy).
    // This is non-critical — just log and continue.
    console.debug('[chat] Wake lock request failed:', err instanceof Error ? err.message : String(err))
  }
}

/** @param {WakeLockHost} owner */
export function _releaseWakeLock(owner) {
  owner._wakeLockRequest = null
  const wakeLock = owner._wakeLock
  owner._wakeLock = null
  wakeLock?.release()
}
