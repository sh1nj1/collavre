// @ts-check
/**
 * @import {QueueItem, QueueState} from './queue_reconciliation'
 * @typedef {QueueState & {failedItems: QueueItem[], saveFailedToLocalStorage: () => void}} RecoverableQueue
 */

import { recordRestoredCompletion } from './queue_reconciliation'

// Retain executing snapshots and their callbacks; only carry their fields into
// newer requests, with later updates taking precedence over failed snapshots.
/**
 * @param {RecoverableQueue} queue
 * @param {string | undefined} dedupeKey
 */
export function unacknowledgedBody(queue, dedupeKey) {
  if (!dedupeKey) return {}
  return [...queue.failedItems, ...queue.queue]
    .filter(item => item.dedupeKey === dedupeKey)
    .reduce((body, item) => ({ ...body, ...item.body }), {})
}

/**
 * @param {RecoverableQueue} queue
 * @param {QueueItem} item
 */
export function acknowledgeQueuedRequest(queue, item) {
  recordRestoredCompletion(queue, item)
  queue.failedItems = queue.failedItems.filter(failed => !item.dedupeKey || failed.dedupeKey !== item.dedupeKey)
  queue.saveFailedToLocalStorage()
}

// Cleanup belongs to the unacknowledged snapshot, even after editor state resets.
/**
 * @param {RecoverableQueue} queue
 * @param {string | undefined} dedupeKey
 */
export function unacknowledgedAttachmentIds(queue, dedupeKey) {
  if (!dedupeKey) return []
  return [...queue.failedItems, ...queue.queue]
    .filter(item => item.dedupeKey === dedupeKey)
    .flatMap(item => item.deletedAttachmentIds || [])
}
