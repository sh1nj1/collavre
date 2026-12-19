// @ts-check
/**
 * Choose what the composer should display after a successful send. A local
 * edit wins over storage while the same chat is open. A different chat owns
 * its input, so never copy the old draft into it.
 *
 * @param {object} state
 * @param {boolean} state.editing
 * @param {boolean} state.borrowed
 * @param {boolean} state.stashed
 * @param {boolean} state.hasKey
 * @param {boolean} state.sameChat
 * @param {boolean} state.localChange
 * @param {boolean} state.storageChange
 * @returns {'restore' | 'keep' | 'clear' | 'leave'}
 */
export function draftAction({ editing, borrowed, stashed, hasKey, sameChat, localChange, storageChange }) {
  if (editing || borrowed) return 'restore'
  if (!hasKey) return 'leave'
  if (sameChat && localChange) return 'keep'
  if (sameChat && storageChange) return 'restore'
  if (stashed || localChange || storageChange) return 'leave'
  return 'clear'
}
