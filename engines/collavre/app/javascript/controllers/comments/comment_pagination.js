import { safeHtml } from '../../lib/html_escape.js'
import * as previousMessageNavigation from './previous_message_navigation'
import { renderInitialComments } from './render_initial_comments'
import { renderMarkdownInContainer } from '../../lib/utils/markdown'
import { beginCommentsReload } from './pagination_state'

export function loadInitialComments(owner, { firstPage = false } = {}) {
  if (!owner.creativeId) return
  if (owner.selection.size > 0) return

  const requestVersion = beginCommentsReload(owner)
  owner.updateFirstMessageButton()
  const latestId = firstPage && owner.allNewerLoaded ? owner.getMaxId() : null
  const requestedHighlightId = owner.highlightAfterLoad
  const params = requestedHighlightId ? { around_comment_id: requestedHighlightId } : {}

  // The forward cursor returns one ascending page, regardless of topic length.
  if (firstPage) params.after_id = 0
  const requestTopicId = owner.currentTopicId || ""
  const requestCreativeId = owner.creativeId

  // Resolves true when this load rendered, false when it rendered an error,
  // and undefined when it was superseded. Callers may ignore it.
  return owner.fetchComments(params, { loadVersion: requestVersion }).then((html) => {
    // Discard stale responses if creative or topic changed while fetching.
    // This prevents a race condition where switching creatives causes
    // the old creative's comments to overwrite the new creative's list.
    if (requestVersion !== owner._loadCommentsVersion) return
    if (owner.creativeId !== requestCreativeId) return
    // A server-resolved deep link moves currentTopicId off the topic this
    // request asked for. That is this request's own answer, not a stale one,
    // so the topic guard has to let it through — otherwise the list sits on
    // "Loading..." forever for every comment link pointing outside the
    // restored topic.
    if (!owner.isServerResolvedTopic(requestVersion) &&
        String(owner.currentTopicId || "") !== String(requestTopicId)) return

    renderInitialComments(owner, html, { firstPage, latestId, requestedHighlightId })
    return true
  }).catch((error) => {
    if (requestVersion !== owner._loadCommentsVersion) return
    if (owner.creativeId !== requestCreativeId) return
    if (!owner.isServerResolvedTopic(requestVersion) &&
        String(owner.currentTopicId || "") !== String(requestTopicId)) return
    owner.listTarget.innerHTML = safeHtml`<div class="comments-list-error">${error.message}</div>`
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
