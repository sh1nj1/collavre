// @ts-check
/** @import {QueueItem, QueueState} from './queue_reconciliation' */

// Dependency operations (creation/type changes/archive) need acknowledgment.
/**
 * @param {QueueState} manager
 * @param {string | undefined} dedupeKey
 * @returns {Promise<void>}
 */
export function waitForQueuedRequests(manager, dedupeKey) {
  if (!dedupeKey || !manager.queue.some(item => item.dedupeKey === dedupeKey)) return Promise.resolve()
  return new Promise((resolve, reject) => {
      const cleanup = () => {
          window.removeEventListener('api-queue-request-completed', completed)
          window.removeEventListener('api-queue-request-failed', failed)
      }
      const completed = () => {
          if (manager.queue.some(item => item.dedupeKey === dedupeKey)) return
          cleanup()
          resolve()
      }
      /** @param {Event} event */
      const failed = event => {
          const { detail } = /** @type {CustomEvent<{item: QueueItem, error: unknown}>} */ (event)
          if (detail.item.dedupeKey !== dedupeKey) return
          cleanup()
          reject(detail.error)
      }
      window.addEventListener('api-queue-request-completed', completed)
      window.addEventListener('api-queue-request-failed', failed)
  })
}

/**
 * @template T
 * @param {Array<(data: T) => void>} existing
 * @param {((data: T) => void) | null | undefined} incoming
 * @returns {((data: T) => void) | null}
 */
export function mergeQueueCallbacks(existing, incoming) {
    const callbacks = [...existing, incoming].filter(callback => typeof callback === 'function')
    if (!callbacks.length) return null
    return data => callbacks.forEach(callback => {
        try { callback(data) } catch (error) { console.error('Queue callback failed:', error) }
    })
}
