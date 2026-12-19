import { highlightComment } from './comment_highlight'
import { loadQuoteHistory } from '../../lib/quote_history'
import { safeHtml } from '../../lib/html_escape.js'
import { finishTextSelection, setMessageSelection, startsTextSelection, toggleSelectionFromMessage } from './message_selection'
import { followTopicReference } from './topic_reference_navigation'
import * as previousMessageNavigation from './previous_message_navigation'
import { createDragDropRegistry } from '../../lib/dnd/registry'
import { getDragKind, readDragData } from '../../lib/dnd/envelope'
import { Controller } from '@hotwired/stimulus'
import { updateCsrfTokenFromResponse } from '../../lib/api/csrf_fetch'
import { throwCommentListError, syncCommentListProgress } from './comment_list_response'
import CommentReadTracker from './comment_read_tracker'
import PrevMessageNavigator from './prev_message_navigator'
import { paginationItems, resetPaginationState } from './pagination_state'
import SubTopicSource from './sub_topic_source'
import * as selectionActions from './comment_selection_actions'
import * as actions from './comment_actions'
import * as pages from './comment_pagination'

// CommonPopup is now used via TopicSearchController (Stimulus)

// Gestures that mean the user moved the list themselves, invalidating the
// previous-message anchor. Only user input fires these — our own smooth scroll
// does not.
const PREV_MSG_USER_INPUT_EVENTS = ['wheel', 'touchstart', 'keydown', 'pointerdown']

export default class extends Controller {
  static targets = ['list', 'split', 'sourcePane']

  connect() {
    this.firstMessageButton = this.element.querySelector('#scroll-first-msg-btn')
    this.selection = new Set()
    resetPaginationState(this)
    this.movingComments = false
    this.manualSearchQuery = null
    this.initialLoadComplete = false
    this.highlightCreativeId = null
    this._loadCommentsVersion = 0
    this.markReadTimeout = null
    this.commentReadTracker = new CommentReadTracker(this)
    this.prevMsgNavigator = new PrevMessageNavigator()

    this.handleScroll = this.handleScroll.bind(this)
    this.handlePrevMsgUserInput = this.handlePrevMsgUserInput.bind(this)
    this.handleChange = this.handleChange.bind(this)
    this.handleClick = this.handleClick.bind(this)
    this.handleSubmit = this.handleSubmit.bind(this)

    // Check for deep link in URL
    const urlParams = new URLSearchParams(window.location.search)
    this.deepLinkCommentId = urlParams.get('comment_id') || urlParams.get('highlight_comment_id')

    this.handleStreamRender = this.handleStreamRender.bind(this)

    this.listTarget.addEventListener('scroll', this.handleScroll)
    PREV_MSG_USER_INPUT_EVENTS.forEach((name) => {
      this.listTarget.addEventListener(name, this.handlePrevMsgUserInput)
    })
    this.listTarget.addEventListener('change', this.handleChange)
    this.listTarget.addEventListener('click', this.handleClick)
    this.listTarget.addEventListener('submit', this.handleSubmit)
    document.addEventListener('turbo:before-stream-render', this.handleStreamRender)

    this.observeListMutations()
    this.subTopicSource = SubTopicSource.connect(this)

    // If we have a creativeId from data attribute or parent (unlikely directly on list, 
    // usually set via onPopupOpened), try loading.
    // If not, onPopupOpened will trigger it.
    if (this.element.dataset.creativeId && this.element.dataset.docked !== 'true') {
      this.creativeId = this.element.dataset.creativeId
      this.loadInitialComments()
    }

    this.handleTopicChange = this.handleTopicChange.bind(this)
    this.element.addEventListener('comments--topics:change', this.handleTopicChange)

    // Drag and drop handlers for moving comments to topics
    this.handleMoveToTopic = this.handleMoveToTopic.bind(this)
    this.dnd = createDragDropRegistry({ root: this.listTarget, getKind: getDragKind, readData: readDragData })
    this.dnd.registerDragSource({ selector: '.comment-item[draggable="true"]',
      onDragStart: ({ event }) => this.handleDragStart(event),
      onDragEnd: () => this.listTarget.classList.remove('dragging-comments') })
    this.element.addEventListener('comments--topics:move-to-topic', this.handleMoveToTopic)

  }

  handleTopicChange(event) {
    const nextTopicId = event.detail.topicId
    if (
      this.currentTopicId !== undefined &&
      String(this.currentTopicId || '') === String(nextTopicId || '')
    ) return

    // During notifyChildControllers, topic loading fires change events before
    // onPopupOpened sets up highlightAfterLoad. Suppress these to avoid a
    // race where a non-highlight load overwrites the deep-link highlight load.
    if (this.suppressTopicChangeLoad) {
      this.flushPendingRead()
      this.currentTopicId = nextTopicId
      return
    }
    this.flushPendingRead()
    this.currentTopicId = nextTopicId
    // A user-selected topic supersedes any outstanding deep-link window.
    // The old request is discarded by the topic/version guards below, while
    // this replacement load starts from the selected topic's latest messages.
    this.highlightAfterLoad = null
    this.highlightCreativeId = null
    this.resetToLatest()
  }

  disconnect() {
    this.flushPendingRead({ keepalive: true })
    this.listTarget.removeEventListener('scroll', this.handleScroll)
    PREV_MSG_USER_INPUT_EVENTS.forEach((name) => {
      this.listTarget.removeEventListener(name, this.handlePrevMsgUserInput)
    })
    this.listTarget.removeEventListener('change', this.handleChange)
    this.listTarget.removeEventListener('click', this.handleClick)
    this.listTarget.removeEventListener('submit', this.handleSubmit)
    this.dnd?.destroy()
    this.subTopicSource?.disconnect()
    document.removeEventListener('turbo:before-stream-render', this.handleStreamRender)
    if (this.listObserver) {
      this.listObserver.disconnect()
      this.listObserver = null
    }
    this.element.removeEventListener('comments--topics:change', this.handleTopicChange)
    this.element.removeEventListener('comments--topics:move-to-topic', this.handleMoveToTopic)
  }

  get popupController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--popup')
  }

  get formController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--form')
  }

  get presenceController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--presence')
  }

  onPopupOpened({ creativeId, highlightId, topicId } = {}) {
    this.flushPendingRead()
    const normalizedCreativeId = String(creativeId || '')
    const pendingHighlight = String(this.highlightCreativeId || '') === normalizedCreativeId
      ? this.highlightAfterLoad
      : null
    this.creativeId = creativeId
    this.getCommentReadTracker().resetRenderedSnapshot()
    this.initialLoadComplete = false
    // highlightId from popup args takes precedence, else fallback to URL param if first load
    this.highlightAfterLoad = highlightId || pendingHighlight || this.deepLinkCommentId
    this.highlightCreativeId = this.highlightAfterLoad ? normalizedCreativeId : null

    if (topicId !== undefined) {
      this.currentTopicId = topicId
    }

    // Clear URL param after using it once to avoid stuck state
    this.deepLinkCommentId = null

    this.resetState()
    this.listTarget.innerHTML = this.element.dataset.loadingHtml || '<div class="comments-loading" role="status" data-controller="comments--loading"><span class="creative-loading-indicator" aria-hidden="true"><span class="creative-loading-dot">.</span><span class="creative-loading-dot">.</span><span class="creative-loading-dot">.</span></span></div>'
    this.loadInitialComments()
  }

  onPopupClosed() {
    this.flushPendingRead()
    this._loadCommentsVersion += 1
    this.creativeId = null
    this.getCommentReadTracker().resetRenderedSnapshot()
    this.highlightAfterLoad = null
    this.highlightCreativeId = null
    this.suppressTopicChangeLoad = false
    this.resetState()
    this.listTarget.replaceChildren()
    this.subTopicSource?.clear()
    this.initialLoadComplete = false
  }

  resetState() {
    this.clearSelection()
    resetPaginationState(this)
    this.movingComments = false
    this.manualSearchQuery = null
  }

  resetToLatest() {
    this.resetState()
    this.listTarget.innerHTML = this.element.dataset.loadingHtml || '<div class="comments-loading" role="status" data-controller="comments--loading"><span class="creative-loading-indicator" aria-hidden="true"><span class="creative-loading-dot">.</span><span class="creative-loading-dot">.</span><span class="creative-loading-dot">.</span></span></div>'
    // Optimistically set if we know it
    this.listTarget.dataset.currentTopicId = this.currentTopicId || ""
    this.loadInitialComments()
  }

  scrollToFirstMessage() {
    if (!this.initialLoadComplete || this.selection.size) return
    if (!this.allOlderLoaded) return this.loadInitialComments({ firstPage: true })
    this.showFirstMessage()
  }

  showFirstMessage() {
    const first = paginationItems(this.listTarget, this.currentTopicId)[0]
    if (first) this.navigateToMessage(first)
  }

  updateFirstMessageButton() {
    previousMessageNavigation.updateFirstMessageButton(this)
  }

  loadInitialComments(...args) { return pages.loadInitialComments(this, ...args) }
  isServerResolvedTopic(requestVersion) { return pages.isServerResolvedTopic(this, requestVersion) }
  loadOlderComments() { return pages.loadOlderComments(this) }
  loadQuoteHistory = loadQuoteHistory

  loadNewerComments() { return pages.loadNewerComments(this) }
  paginationRequestContext() { return pages.paginationRequestContext(this) }
  isCurrentPaginationContext(...args) { return pages.isCurrentPaginationContext(this, ...args) }

  fetchComments(params = {}, { loadVersion, pagination = false } = {}) {
    const urlParams = new URLSearchParams(params)
    if (this.manualSearchQuery) {
      urlParams.set('search', this.manualSearchQuery)
    }
    if (this.currentTopicId) {
      urlParams.set('topic_id', this.currentTopicId)
    }
    // The message a sub-topic hangs off goes to its own pane (./sub_topic_source).
    if (this.subTopicSource) urlParams.set('source_pane', '1')
    const creativeId = this.creativeId
    return fetch(`/creatives/${creativeId}/comments?${urlParams.toString()}`).then(async (response) => {
      // Keep the token in sync when the browser resumes from a background or frozen state.
      updateCsrfTokenFromResponse(response)
      if (!response.ok) await throwCommentListError(response, this.element)

      const serverTopicId = response.headers.get("X-Topic-Id")
      const renderedTopicIds = response.headers.get("X-Rendered-Topic-Ids")
      const renderedTopicWatermarks = response.headers.get("X-Rendered-Topic-Watermarks")
      const superseded = loadVersion !== undefined && loadVersion !== this._loadCommentsVersion
      syncCommentListProgress(this, response, { creativeId, superseded, pagination })
      // Only replace this snapshot for a full list load. Pagination requests
      // happen later and may observe a topic-strip archive change without
      // rendering that topic's existing history.
      if (loadVersion !== undefined && !pagination && !superseded && !this.currentTopicId && renderedTopicIds !== null) {
        this.getCommentReadTracker().captureRenderedSnapshot(
          renderedTopicIds,
          renderedTopicWatermarks
        )
      }
      // A load superseded while in flight must not retopic anything: its own HTML
      // is dropped, so moving currentTopicId (and the strip, and the form) to its
      // answer would leave the surviving load rendering into a selection it never
      // asked for.
      if (serverTopicId !== null && serverTopicId !== undefined && !pagination && !superseded) {
        // Server says we are in this topic. 
        // If it differs from current, update state.

        // Normalize IDs to handle undefined/null/empty string consistently
        const currentStr = (this.currentTopicId || "").toString()
        const serverStr = serverTopicId.toString()

        if (currentStr !== serverStr) {
          this.currentTopicId = serverTopicId
          // Tell loadInitialComments' stale-topic guard that this switch is the
          // answer to the load it is still awaiting. Stamp the version of the
          // request that actually carried the header, not the controller's
          // latest: reading the latest would hand the exemption to a newer load
          // that never asked for a topic switch.
          this._serverTopicRequestVersion = loadVersion
          // Notify topics controller to update UI
          const event = new CustomEvent("comments--topics:update-selection", { detail: { topicId: serverTopicId } })
          window.dispatchEvent(event)
          // Ideally direct controller access, but event bus is safer if decoupled.
          // Or access via popupController?
          if (this.popupController && this.popupController.topicsController) {
            // Deep link / around_comment_id resolution from server must win over
            // saved topic state for the current popup session.
            this.popupController.topicsController.setOverrideTopicId(serverTopicId)
            // Go through selectTopic, not updateSelectionUI: a deep link can resolve
            // to an archived topic, whose chip exists only while the archived section
            // is expanded, and form_controller learns the active topic solely from the
            // change event — without it a reply posts into the previously selected
            // conversation. The reload this event would normally trigger is already
            // ruled out: this.currentTopicId was set to serverTopicId just above, so
            // handleTopicChange's equality guard returns before resetToLatest() can
            // discard the highlight window.
            this.popupController.topicsController.selectTopic(serverTopicId)

            // Also update data attribute for CSS scoping
            this.listTarget.dataset.currentTopicId = serverTopicId || ""
          }
        } else {
          // Ensure data attribute is synced even if no change detected (e.g. initial load)
          this.listTarget.dataset.currentTopicId = this.currentTopicId || ""
        }
      }
      return response.text()
    })
  }

  applySearchQuery(query) {
    this.flushPendingRead()
    this.resetState()
    this.manualSearchQuery = query
    this.listTarget.innerHTML = this.element.dataset.loadingHtml || '<div class="comments-loading" role="status" data-controller="comments--loading"><span class="creative-loading-indicator" aria-hidden="true"><span class="creative-loading-dot">.</span><span class="creative-loading-dot">.</span><span class="creative-loading-dot">.</span></span></div>'
    this.loadInitialComments()
  }

  getMinId() {
    const first = paginationItems(this.listTarget, this.currentTopicId)[0]
    return first ? parseInt(first.dataset.commentId || first.dataset.changeSetId) : null
  }

  getMaxId() {
    const items = paginationItems(this.listTarget, this.currentTopicId)
    const last = items[items.length - 1]
    return last ? parseInt(last.dataset.commentId || last.dataset.changeSetId) : null
  }

  // Public seam for sibling controllers that scroll the list on their own
  // (e.g. the review-quote chip). Lets them drop the prev-message anchor at the
  // choke point without reaching into the navigator's internals.
  notifyProgrammaticScroll() {
    this.prevMsgNavigator?.notifyProgrammaticScroll()
  }

  highlightComment(commentId) {
    highlightComment.call(this, commentId)
  }

  markCommentsRead() {
    this.getCommentReadTracker().markCommentsRead()
  }

  flushPendingRead({ keepalive = false } = {}) {
    this.getCommentReadTracker().flushPendingRead({ keepalive })
  }

  updateReadPointer(creativeId, topicId, topicIds = null, topicWatermarks = null, { keepalive = false } = {}) {
    this.getCommentReadTracker().updateReadPointer({
      creativeId,
      topicId,
      topicIds,
      topicWatermarks,
      keepalive,
    })
  }

  handlePrevMsgUserInput() {
    this.pendingPreviousMessageNavigation = null
    this.prevMsgNavigator.notifyUserInput()
  }

  handleScroll() {
    if (!this.initialLoadComplete) return

    // Standard Column:
    // scrollTop = 0 is Top (Oldest).
    // scrollTop = Max is Bottom (Newest).

    const { scrollTop, scrollHeight, clientHeight } = this.listTarget

    this.updateFirstMessageButton()
    if (scrollTop < 50) {
      this.loadOlderComments()
    }

    const distToBottom = scrollHeight - clientHeight - scrollTop
    if (distToBottom < 50) {
      if (!this.allNewerLoaded) {
        this.loadNewerComments()
      }
    }
    this.updateStickiness()
  }

  handleChange(event) {
    const checkbox = event.target instanceof Element ? event.target.closest('.comment-select-checkbox') : null
    if (!checkbox) return
    this.handleSelectionChange(checkbox)
  }

  handleTextSelectionStart(event) { this.textSelectionStarted = startsTextSelection(this.listTarget, event) }

  handleTextSelectionEnd(event) { finishTextSelection(this, event) }

  handleClick(event) {
    const target = event.target instanceof Element ? event.target : null
    if (!target) return

    // Creative history buttons (change set approve/reject/revert, also under a
    // document-mode review reply) reuse the approve/deny classes but are not ours.
    if (target.closest('.comment-select-checkbox, [data-controller~="creative-history"]')) return

    if (followTopicReference(this, event, target)) return

    const copyBtn = target.closest('.copy-comment-link-btn')
    if (copyBtn) {
      event.preventDefault()
      this.copyCommentLink(copyBtn)
      return
    }

    if (target.closest('.edit-comment-action-btn')) {
      event.preventDefault()
      this.openActionEditor(this.getActionContainer(target.closest('.edit-comment-action-btn')))
      return
    }
    if (target.closest('.cancel-comment-action-edit-btn')) {
      event.preventDefault()
      this.closeActionEditor(this.getActionContainer(target.closest('.cancel-comment-action-edit-btn')))
      return
    }
    if (target.classList.contains('convert-comment-btn')) {
      event.preventDefault()
      this.convertComment(target)
      return
    }
    if (target.classList.contains('approve-comment-btn')) {
      event.preventDefault()
      this.decideComment(target, 'approve')
      return
    }
    if (target.classList.contains('deny-comment-btn')) {
      event.preventDefault()
      return this.decideComment(target, 'deny')
    }
    if (target.classList.contains('edit-comment-btn')) {
      event.preventDefault()
      return this.editComment(target)
    }
    toggleSelectionFromMessage(event, target)
  }

  handleSubmit(event) {
    const form = event.target
    if (!(form instanceof HTMLFormElement)) return

    // Handle action edit forms
    if (form.classList.contains('comment-action-edit-form')) {
      event.preventDefault()
      this.updateCommentAction(form)
    }

    // Note: main comment form is handled by form_controller.js, but if it emits events here?
    // Actually form_controller handleSubmit calls this list controller? No, distinct.
  }

  // A comment with no topic is never archived, so the empty check also keeps
  // this off the topics controller for the common case.
  isArchivedTopicMessage(topicId) {
    if (!topicId) return false
    return Boolean(this.popupController?.topicsController?.isArchivedTopic?.(topicId))
  }

  // All Messages sends a bounded per-topic snapshot so a later archive change
  // cannot mark comments the list did not render as read. A visible live append
  // extends that bound for its already-rendered topic before the read debounce
  // captures it. Only pagination may add a new topic: its comment is already
  // visible in the DOM. Live streams still fence topics outside the initial
  // snapshot because older history for those topics may be unseen.
  recordRenderedAllTopicWatermarks(comments, { includeNewTopics = false } = {}) {
    return this.getCommentReadTracker().recordRenderedAllTopicWatermarks(comments, { includeNewTopics })
  }

  reportRenderedAllTopics() {
    this.getCommentReadTracker().reportRenderedAllTopics()
  }

  isOutsideRenderedAllTopics(topicId) {
    return this.getCommentReadTracker().isOutsideRenderedAllTopics(topicId)
  }

  getCommentReadTracker() {
    this.commentReadTracker ||= new CommentReadTracker(this)
    return this.commentReadTracker
  }

  handleStreamRender(event) {
    // Only care about streams targeting our list
    if (event.target.target !== 'comments-list') return

    // Deduplication: If manually appended by form_controller, block the stream echo.
    let appendedComment = null
    if (event.target.action === 'append') {
      const templateContent = event.target.templateContent || event.target.querySelector('template')?.content
      const firstChild = templateContent?.firstElementChild
      appendedComment = firstChild

      // Check for topic context mismatch. Runs ahead of the search block below:
      // both block the append, but only this one badges, and the badge is the
      // sole notice that an out-of-view conversation moved. Search suppressing
      // it would hide an archived topic's traffic completely, since the archived
      // section carries no other signal.
      if (firstChild && firstChild.dataset.topicId !== undefined) {
        const messageTopicId = firstChild.dataset.topicId
        const currentTopicId = this.currentTopicId || ""

        // If we are in a specific topic (currentTopicId is set)
        // AND the message is for a different topic.
        //
        // All Messages (currentTopicId === "") takes everything except archived
        // topics: CommentsController#index filters those out of this view, so
        // letting a live one in would show a message that vanishes on reload.
        // Both cases badge the topic instead of appending.
        const isForeignTopic = currentTopicId
          ? String(currentTopicId) !== String(messageTopicId)
          : this.isArchivedTopicMessage(messageTopicId) || this.isOutsideRenderedAllTopics(messageTopicId)

        if (isForeignTopic) {
          event.preventDefault()
          // Dispatch event for topics controller to show badge
          const customEvent = new CustomEvent("comments--topics:new-message", {
            detail: { topicId: messageTopicId }
          })
          window.dispatchEvent(customEvent)
          return
        }
      }

      // A search-filtered list is the result set of a query, and the match runs
      // server-side over the raw content. A live append carries no verdict on
      // whether it matches, so letting it in drops an unrelated message into the
      // results — and, when there were none, takes the "no results" notice with
      // it (comments--placeholder clears on any .comment-item arriving). Blocked
      // like history mode below; the next search or reset re-queries the server.
      if (this.manualSearchQuery) {
        event.preventDefault()
        return
      }

      if (firstChild && firstChild.id && document.getElementById(firstChild.id)) {
        event.preventDefault()
        return
      }
    }

    // If we are in "History Mode" (not all newer loaded), we BLOCK live updates.
    // The user must scroll down or click "jump to latest" to see them.
    // This prevents the DOM from growing or shifting while viewing history.
    if (!this.allNewerLoaded) {

      event.preventDefault()
      // Optional: Show a "New messages" indicator?
      // For now, strict requirement: "do not add to DOM".
    } else {
      // The append is about to become visible. Mark it read after the existing
      // debounce, so a reconnect or popup close cannot turn a viewed live
      // message back into an unread one.
      if (event.target.action === 'append') {
        this.recordRenderedAllTopicWatermarks(appendedComment)
        this.markCommentsRead()
      }
    }
  }

  handleSelectionChange(checkbox) {
    setMessageSelection(checkbox, this.selection)
    this.updateDraggableState()
    this.notifySelectionChange()
    this.updateSelectionActionBar()
  }

  updateSelectionActionBar() { return selectionActions.updateSelectionActionBar(this) }
  deleteSelectedComments() { return selectionActions.deleteSelectedComments(this) }
  mergeSelectedComments() { return selectionActions.mergeSelectedComments(this) }
  branchSelectedComments() { return selectionActions.branchSelectedComments(this) }

  openTopicSearchPopup(event) {
    if (this.selection.size === 0) return

    const commentIds = Array.from(this.selection)

    const openWithController = (controller, btnRect) => {
      controller.openForCreative(
        this.creativeId,
        btnRect,
        (topic) => {
          if (topic.created) {
            this.clearSelection()
            this.switchToTopic(topic.id)
          } else {
            this.handleMoveToTopic({ detail: { commentIds, targetTopicId: topic.id } })
          }
        },
        this.element.dataset.topicMainText || 'Main',
        commentIds
      )
    }

    const btnRect = event.currentTarget.getBoundingClientRect()
    let modal = document.getElementById('topic-search-modal')

    if (modal) {
      // Modal already exists — controller should be connected
      const controller = this.application.getControllerForElementAndIdentifier(modal, 'topic-search')
      if (controller) {
        openWithController(controller, btnRect)
      }
      return
    }

    // First time: create modal and wait for Stimulus to connect
    modal = document.createElement('div')
    modal.id = 'topic-search-modal'
    modal.className = 'common-popup'
    modal.style.display = 'none'
    modal.dataset.controller = 'topic-search'
    modal.dataset.createAndMoveText = this.element.dataset.topicCreateAndMoveText || 'Create "%{name}" and move'
    modal.innerHTML = safeHtml`
      <button type="button" class="popup-close-btn" data-topic-search-target="close">&times;</button>
      <input type="text" class="shared-input-surface" style="width:100%;margin-bottom:0.5em;"
        placeholder="${this.element.dataset.topicSearchPlaceholderText || 'Search topics...'}"
        data-topic-search-target="input">
      <ul class="common-popup-list" data-popup-list data-topic-search-target="list"></ul>
    `
    document.body.appendChild(modal)

    // Wait for Stimulus to connect the controller, then open
    requestAnimationFrame(() => {
      const controller = this.application.getControllerForElementAndIdentifier(modal, 'topic-search')
      if (controller) {
        openWithController(controller, btnRect)
      } else {
        console.error('topic-search controller not found after creation')
      }
    })
  }

  updateDraggableState() { return selectionActions.updateDraggableState(this) }
  handleDragStart(event) { return selectionActions.handleDragStart(this, event) }
  handleMoveToTopic(event) { return selectionActions.handleMoveToTopic(this, event) }
  notifySelectionChange() { return selectionActions.notifySelectionChange(this) }
  selectAll() { return selectionActions.selectAll(this) }
  selectCheckboxes(checkboxes) { return selectionActions.selectCheckboxes(this, checkboxes) }
  clearSelection() { return selectionActions.clearSelection(this) }
  copyCommentLink(button) { return actions.copyCommentLink(this, button) }
  showCopyFeedback(commentElement, message) { return actions.showCopyFeedback(this, commentElement, message) }
  switchToTopic(topicId) { return actions.switchToTopic(this, topicId) }
  topicQueryString() { return actions.topicQueryString(this) }
  convertComment(button) { return actions.convertComment(this, button) }
  reloadCreativeChildren() { return actions.reloadCreativeChildren(this) }
  reloadCreativeTree() { return actions.reloadCreativeTree(this) }
  decideComment(button, action) { return actions.decideComment(this, button, action) }
  editComment(button) { return actions.editComment(this, button) }
  updateCommentAction(form) { return actions.updateCommentAction(this, form) }
  openMoveModal(event) { return selectionActions.openMoveModal(this, event) }
  moveSelectedComments(targetId) { return selectionActions.moveSelectedComments(this, targetId) }

  scrollToPreviousMessage() {
    return previousMessageNavigation.scrollToPreviousMessage.call(this)
  }

  loadAndNavigateToPreviousMessage(anchorId) {
    return previousMessageNavigation.loadAndNavigateToPreviousMessage.call(this, anchorId)
  }

  navigateToPreviousSibling(anchorId) {
    return previousMessageNavigation.navigateToPreviousSibling.call(this, anchorId)
  }

  fulfillPendingPreviousMessageNavigation() {
    return previousMessageNavigation.fulfillPendingPreviousMessageNavigation.call(this)
  }

  navigateToMessage(target) {
    return previousMessageNavigation.navigateToMessage.call(this, target)
  }

  // UI Helpers
  updateStickiness() {
    this.stickToBottom = this.isNearBottom()
  }

  isNearBottom() {
    return this.listTarget.scrollHeight - this.listTarget.clientHeight - this.listTarget.scrollTop <= 50
  }

  scrollToBottom() {
    // A jump to latest we did not initiate via the button - drop the anchor so
    // the next previous-message click resolves from here, not a stale target.
    this.prevMsgNavigator?.notifyProgrammaticScroll()
    // In column reverse, bottom of scroll might be tricky.
    // Easiest is to set scrollTop to a large value.
    requestAnimationFrame(() => {
      this.listTarget.scrollTop = this.listTarget.scrollHeight
      this.stickToBottom = true
    })
  }

  getActionContainer(element) { return element?.closest('.comment-action-block') }

  openActionEditor(container) { return actions.openActionEditor(this, container) }
  closeActionEditor(container) { return actions.closeActionEditor(this, container) }

  observeListMutations() {
    if (!window.MutationObserver) return
    this.listObserver = new MutationObserver((mutations) => {
      const hasAdded = mutations.some(m => m.addedNodes.length > 0)
      if (hasAdded) {
	if (this.fulfillPendingPreviousMessageNavigation()) return

        // If we are sticking to bottom, force scroll to bottom on new content
        // BUT NOT if we are explicitly loading newer pagination (infinite scroll down)
        if (this.stickToBottom && !this.loadingNewer) {

          this.scrollToBottom()
        } else {

        }
      }
    })
    this.listObserver.observe(this.listTarget, { childList: true, subtree: true })
  }
}
