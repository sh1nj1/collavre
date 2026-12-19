// @ts-check
/**
 * @typedef {object} PaginationState
 * @property {Promise<boolean> | null} loadingOlderPromise
 * @property {{anchorId: string | number, steps: number, promise?: Promise<boolean>} | null} pendingPreviousMessageNavigation
 * @property {boolean} loadingOlder
 * @property {boolean} loadingNewer
 * @property {boolean} allOlderLoaded
 * @property {boolean} allNewerLoaded
 */
/** @param {PaginationState} controller */
export function resetPaginationState(controller) {
  controller.loadingOlderPromise = null
  controller.pendingPreviousMessageNavigation = null
  controller.loadingOlder = false
  controller.loadingNewer = false
  controller.allOlderLoaded = false
  controller.allNewerLoaded = true
}

/** @param {PaginationState & {initialLoadComplete: boolean, prevMsgNavigator: {reset(): void}, _loadCommentsVersion: number}} controller */
export function beginCommentsReload(controller) {
  // Block pagination against the old DOM until the replacement is rendered.
  // Incrementing the version also invalidates any in-flight page requests.
  controller.loadingOlderPromise = null
  controller.pendingPreviousMessageNavigation = null
  controller.loadingOlder = true
  controller.loadingNewer = true
  controller.initialLoadComplete = false
  controller.prevMsgNavigator.reset()
  return ++controller._loadCommentsVersion
}

/**
 * @param {Element} list
 * @param {string | number | null | undefined} topicId
 */
export function paginationItems(list, topicId) {
  // The referenced parent message is visible but belongs to a different history.
  const comments = Array.from(/** @type {NodeListOf<HTMLElement>} */ (list.querySelectorAll('.comment-item'))).filter(({ dataset }) =>
    !topicId || dataset.topicId === undefined || dataset.topicId === String(topicId)
  )
  return comments.length > 0 ? comments : /** @type {NodeListOf<HTMLElement>} */ (list.querySelectorAll('.creative-history-item'))
}
