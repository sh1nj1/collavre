export function resetPaginationState(controller) {
  controller.loadingOlderPromise = null
  controller.pendingPreviousMessageNavigation = null
  controller.loadingOlder = false
  controller.loadingNewer = false
  controller.allOlderLoaded = false
  controller.allNewerLoaded = true
}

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

export function paginationItems(list, topicId) {
  // The referenced parent message is visible but belongs to a different history.
  const comments = Array.from(list.querySelectorAll('.comment-item')).filter(({ dataset }) =>
    !topicId || dataset.topicId === undefined || dataset.topicId === String(topicId)
  )
  return comments.length > 0 ? comments : list.querySelectorAll('.creative-history-item')
}
