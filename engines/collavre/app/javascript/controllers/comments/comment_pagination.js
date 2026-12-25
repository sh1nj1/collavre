import { clearLoadRetry, showLoadError } from './comment_load_retry'
import * as previousMessageNavigation from './previous_message_navigation'
import { renderInitialComments } from './render_initial_comments'
import { renderMarkdownInContainer } from '../../lib/utils/markdown'
import { beginCommentsReload } from './pagination_state'
import { captureReadingPosition, readerLeftPage } from './retry_scroll_anchor'

export function cancelPendingLoad(owner) {
  owner._loadCommentsVersion += 1
  clearLoadRetry(owner)
}

function initialPageParams({ firstPage, requestedHighlightId, position }) {
  const params = requestedHighlightId ? { around_comment_id: requestedHighlightId } : {}
  if (position) params.position_comment_id = position.id
  // The forward cursor returns one ascending page, regardless of topic length.
  if (firstPage) params.after_id = 0
  return params
}

// keepPosition marks a refresh the reader did not ask for (window return,
// reconnect, retry): it reloads the messages being read instead of the latest ones.
export function loadInitialComments(owner, options = {}) {
  if (!owner.creativeId) return
  if (owner.selection.size > 0) return
  return requestInitialComments(owner, options)
}

function requestInitialComments(owner, { firstPage = false, attempt = 0, retrying = false, keepPosition = false }) {
  if (!retrying) clearLoadRetry(owner)
  const requestVersion = beginCommentsReload(owner)
  owner.updateFirstMessageButton()
  const latestId = firstPage && owner.allNewerLoaded ? owner.getMaxId() : null
  const requestedHighlightId = owner.highlightAfterLoad
  const position = keepPosition ? captureReadingPosition(owner, { firstPage, requestedHighlightId }) : null
  const params = initialPageParams({ firstPage, requestedHighlightId, position })

  const requestTopicId = owner.currentTopicId || ""
  const requestCreativeId = owner.creativeId

  const isCurrent = () => requestVersion === owner._loadCommentsVersion &&
    owner.creativeId === requestCreativeId &&
    (owner.isServerResolvedTopic(requestVersion) || String(owner.currentTopicId || "") === String(requestTopicId))

  // Resume resync distinguishes rendered, failed and superseded loads.
  return owner.fetchComments(params, { loadVersion: requestVersion }).then((html) => {
    if (!isCurrent()) return
    clearLoadRetry(owner)
    if (readerLeftPage(owner, html, position)) return requestInitialComments(owner, { attempt, retrying, keepPosition })
    renderInitialComments(owner, html, { firstPage, latestId, requestedHighlightId, retrying, position })
    return true
  }, (error) => {
    if (!isCurrent()) return
    clearLoadRetry(owner)
    showLoadError(owner, error, { firstPage, attempt, isCurrent })
    return false
  })
}

// fetchComments stamps the version of the request whose own response carried
// an X-Topic-Id that moved the selection. Only that request may ignore the
// stale-topic guard; every other load compares unequal and stays guarded.
export function isServerResolvedTopic(owner, requestVersion) {
  return owner._serverTopicRequestVersion !== undefined &&
    owner._serverTopicRequestVersion === requestVersion
}

export function loadOlderComments(owner) {
  return previousMessageNavigation.loadOlderComments.call(owner)
}

export function loadNewerComments(owner) {
  if (owner.loadingNewer || owner.allNewerLoaded || !owner.creativeId) return
  const maxId = owner.getMaxId()
  if (!maxId) return

  const requestContext = owner.paginationRequestContext()
  owner.loadingNewer = true

  owner.fetchComments({ after_id: maxId }, { pagination: true })
    .then((html) => {
      if (!owner.isCurrentPaginationContext(requestContext)) return
      if (html.trim() === '') {

        owner.allNewerLoaded = true
        return
      }
      // Append to end (Visual Bottom)
      owner.listTarget.insertAdjacentHTML('beforeend', html)
      renderMarkdownInContainer(owner.listTarget)
      const addedTopic = owner.recordRenderedAllTopicWatermarks(
        owner.listTarget.querySelectorAll('.comment-item'),
        { includeNewTopics: true },
      )
      if (addedTopic) owner.reportRenderedAllTopics()
      owner.markCommentsRead()
    })
    .finally(() => {
      if (owner.isCurrentPaginationContext(requestContext)) owner.loadingNewer = false
    })
}

export function paginationRequestContext(owner) {
  return {
    creativeId: owner.creativeId,
    topicId: owner.currentTopicId || null,
    loadVersion: owner._loadCommentsVersion,
  }
}

export function isCurrentPaginationContext(owner, { creativeId, topicId, loadVersion }) {
  return owner.element.isConnected &&
    owner.creativeId === creativeId &&
    (owner.currentTopicId || null) === topicId &&
    owner._loadCommentsVersion === loadVersion
}
