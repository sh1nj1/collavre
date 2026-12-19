import { resetFormTopic } from './chat_topic_session'
import { handleCreativeChatClick, resetOpeningTopic } from './creative_chat_navigation'
import { Controller } from '@hotwired/stimulus'
import { clearChatActiveRow, disconnectCreativeProgress } from './popup_creative_progress'
import chatDrafts from '../../lib/chat_drafts'
import PopupFullscreen from './popup_fullscreen'
import PopupMobileHistory from './popup_mobile_history'
import { openingFocusOptions } from './popup_focus'
import { openFromUrl, scheduleOpenFromUrl, clearPendingOpenFromUrl } from './popup_url_open'
import { resumeResync } from './popup_resume_resync'
import { enterDockedMode, saveDockedChat } from './popup_docked_mode'
import * as navigation from './popup_navigation'
import * as layout from './popup_layout'
import * as wakeLock from './popup_wake_lock'
import * as opening from './popup_opening'

const CREATIVE_CLICK_EVENT = 'creative-comments-click'
const CREATIVE_DESTROYED_EVENT = 'creative-destroyed'

export default class extends Controller {
  static targets = [
    'title',
    'progress',
    'list',
    'form',
    'closeButton',
    'closeIcon',
    'expandDockedIcon',
    'leftHandle',
    'rightHandle',
    'fullscreenButton',
    'fullscreenIcon',
    'exitFullscreenIcon',
    'navBack',
    'navContainer',
    'navDropdown',
    'header',
    'typingIndicator',
  ]

  initialize() {
    this.mobileHistory = new PopupMobileHistory(this)
    this.fullscreen = new PopupFullscreen({
      element: this.element,
      isMobile: () => this.isMobile(),
      isDocked: () => this.isDocked(),
      syncUi: entering => this._syncFullscreenUI(entering),
      syncDockedUi: () => this.syncDockedUI(),
      getListController: () => this.listController,
      getTopicsController: () => this.topicsController,
      getCurrentButton: () => this.currentButton,
      setCurrentButton: button => { this.currentButton = button },
    })
  }

  connect() {
    this.currentButton = null
    this.reservedHeight = 0
    this.resizing = null
    this.touchStartY = null
    this.openFromUrlObserver = null
    this.openFromUrlTimeout = null
    this.dockedOpenTimeout = null
    this.openGeneration = 0
    this._wakeLockRequest = null
    this.handleCreativeClick = this.handleCreativeClick.bind(this)
    this.handleCreativeDestroyed = this.handleCreativeDestroyed.bind(this)
    this.handleEditingStart = this.handleEditingStart.bind(this)
    this.handleEditingStop = this.handleEditingStop.bind(this)
    this.handleTouchStart = this.handleTouchStart.bind(this)
    this.handleTouchEnd = this.handleTouchEnd.bind(this)
    this.handleResizeMove = this.handleResizeMove.bind(this)
    this.handleResizeStop = this.handleResizeStop.bind(this)
    this.handleCloseButtonTouchStart = this.handleCloseButtonTouchStart.bind(this)
    this.handleCloseButtonTouchEnd = this.handleCloseButtonTouchEnd.bind(this)
    this.handleOnline = this.handleOnline.bind(this)
    this.handleWindowFocus = this.handleWindowFocus.bind(this)
    this.handleVisibilityChange = this.handleVisibilityChange.bind(this)
    this.handlePopupWheel = this.handlePopupWheel.bind(this)
    this.handleChatNavKeydown = this.handleChatNavKeydown.bind(this)
    this.handleDropdownOutsideClick = this.handleDropdownOutsideClick.bind(this)
    this.handleDockedMediaChange = this.handleDockedMediaChange.bind(this)
    this._longPressTimer = null
    this._longPressTriggered = false
    this._isNavigating = false
    this._headerSwipeStartX = null
    this._headerSwipeStartY = null
    document.addEventListener(CREATIVE_CLICK_EVENT, this.handleCreativeClick)
    document.addEventListener(CREATIVE_DESTROYED_EVENT, this.handleCreativeDestroyed)
    document.addEventListener('creative-editing:start', this.handleEditingStart)
    document.addEventListener('creative-editing:stop', this.handleEditingStop)
    this.element.addEventListener('wheel', this.handlePopupWheel, { passive: false })
    window.addEventListener('online', this.handleOnline)
    window.addEventListener('focus', this.handleWindowFocus)
    document.addEventListener('visibilitychange', this.handleVisibilityChange)
    window.addEventListener('popstate', this.handlePopState)
    this.mobileHistory.connect()
    document.addEventListener('keydown', this.handleChatNavKeydown)
    this.dockedMediaQuery = typeof window.matchMedia === 'function'
      ? window.matchMedia('(min-width: 768px)')
      : {
          matches: window.innerWidth >= 768,
          addEventListener() {},
          removeEventListener() {},
        }
    if (this.element.dataset.docked === 'true') {
      this.dockedMediaQuery.addEventListener('change', this.handleDockedMediaChange)
    }

    // Long press on nav buttons
    this._setupNavLongPress()

    // Horizontal swipe on header for chat navigation
    if (this.hasHeaderTarget) {
      this._addSwipeListeners(this.headerTarget)
    }
    // typingIndicator may connect later — handled by targetConnected callback

    if (this.hasCloseButtonTarget) {
      this.closeButtonTarget.addEventListener('click', () => this.close())
    }
    if (this.hasLeftHandleTarget) {
      this.leftHandleTarget.addEventListener('mousedown', (event) => this.startResize(event, 'left'))
    }
    if (this.hasRightHandleTarget) {
      this.rightHandleTarget.addEventListener('mousedown', (event) => this.startResize(event, 'right'))
    }

    if (this.isMobile()) {
      // Handle touch events directly on the close button to resolve issues on mobile where layout shifts (e.g., keyboard dismissal) cause click events to be lost or delayed.
      this.element.addEventListener('touchstart', this.handleTouchStart)
      this.element.addEventListener('touchend', this.handleTouchEnd)
      if (this.hasCloseButtonTarget) {
        this.closeButtonTarget.addEventListener('touchstart', this.handleCloseButtonTouchStart, { passive: false })
        this.closeButtonTarget.addEventListener('touchend', this.handleCloseButtonTouchEnd)
      }
    }

    document.querySelectorAll('form[action$="/session"]').forEach((form) => {
      form.addEventListener('submit', () => {
        this.formController?.discardDraft()
        chatDrafts.clearAll()
        try {
          window.localStorage.removeItem(layout.SIZE_STORAGE_KEY)
        } catch {
          // Storage can be unavailable on restricted origins; logout must continue.
        }
      })
    })

    if (this.element.dataset.autoFullscreen === 'true') {
      // Auto-fullscreen: open popup for creative then enter fullscreen
      delete this.element.dataset.autoFullscreen
      // Set previous URL to creative page (not the fullscreen URL)
      const creativeId = this.element.dataset.creativeId
      if (creativeId) {
        this._previousUrl = `/creatives/${creativeId}`
      }
      requestAnimationFrame(() => {
        this.openForCreative({ trackHistory: false })
        this._enterFullscreenImmediate()
      })
    } else if (this.isFullscreen()) {
      // Sync UI for initial fullscreen state (legacy fullscreen page)
      this._syncFullscreenUI(true)
      // Defer to ensure all sibling controllers are connected
      requestAnimationFrame(() => this.openForCreative())
    } else if (this.isDocked()) {
      this.enterDockedMode({ restore: true })
    } else {
      // Wait for sibling controllers before opening a server-rendered inbox button.
      scheduleOpenFromUrl(this)
    }
  }

  disconnect() {
    disconnectCreativeProgress(this)
    this._releaseWakeLock()
    this.clearPendingOpenFromUrl()
    if (this.dockedOpenTimeout) window.clearTimeout(this.dockedOpenTimeout)
    document.removeEventListener(CREATIVE_CLICK_EVENT, this.handleCreativeClick)
    document.removeEventListener(CREATIVE_DESTROYED_EVENT, this.handleCreativeDestroyed)
    document.removeEventListener('creative-editing:start', this.handleEditingStart)
    document.removeEventListener('creative-editing:stop', this.handleEditingStop)
    this.element.removeEventListener('wheel', this.handlePopupWheel)
    window.removeEventListener('online', this.handleOnline)
    window.removeEventListener('focus', this.handleWindowFocus)
    document.removeEventListener('visibilitychange', this.handleVisibilityChange)
    window.removeEventListener('popstate', this.handlePopState)
    this.mobileHistory.disconnect()
    document.removeEventListener('keydown', this.handleChatNavKeydown)
    this.dockedMediaQuery?.removeEventListener('change', this.handleDockedMediaChange)
    document.removeEventListener('click', this.handleDropdownOutsideClick)
    this._clearLongPressTimer()
    if (this.hasHeaderTarget) {
      this._removeSwipeListeners(this.headerTarget)
    }
    if (this.hasTypingIndicatorTarget) {
      this._removeSwipeListeners(this.typingIndicatorTarget)
    }
    window.removeEventListener('mousemove', this.handleResizeMove)
    window.removeEventListener('mouseup', this.handleResizeStop)
    if (this.isMobile()) {
      this.element.removeEventListener('touchstart', this.handleTouchStart)
      this.element.removeEventListener('touchend', this.handleTouchEnd)
      if (this.hasCloseButtonTarget) {
        this.closeButtonTarget.removeEventListener('touchstart', this.handleCloseButtonTouchStart)
        this.closeButtonTarget.removeEventListener('touchend', this.handleCloseButtonTouchEnd)
      }
    }
  }

  get listController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--list')
  }

  get formController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--form')
  }

  get presenceController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--presence')
  }

  get topicsController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--topics')
  }

  get contextsController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--contexts')
  }

  get loopStatusController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--loop-status')
  }

  handleCreativeClick(event) {
    handleCreativeChatClick(this, event.detail || {})
  }

  reloadDockedHighlight(creativeId, highlightId) { return opening.reloadDockedHighlight(this, creativeId, highlightId) }
  resetDockedToEmpty() { return opening.resetDockedToEmpty(this) }
  handleCreativeDestroyed(event) { return opening.handleCreativeDestroyed(this, event) }
  handleEditingStart() { return opening.handleEditingStart(this) }

  handleEditingStop() {
    this.element.classList.remove('editor-behind')
  }

  open(...args) { return opening.open(this, ...args) }
  openForCreative(...args) { return opening.openForCreative(this, ...args) }
  dispatchPopupOpened(creativeId, linkTarget) { return opening.dispatchPopupOpened(this, creativeId, linkTarget) }

  async notifyChildControllers({ creativeId, canComment, highlightId, topicId, openGeneration }) {
    const focusOptions = openingFocusOptions(this.currentButton)
    resetOpeningTopic(this, { creativeId, highlightId, topicId })
    // Drop the previous creative's topic selection from the form controller
    // synchronously, BEFORE topics loadTopics() dispatches `comments--topics:change`
    // (which repopulates these via handleTopicChange). Doing it later — e.g. in
    // formController.onPopupOpened, which runs after the topics await — would
    // erase the topic that restoreSelection() just restored from the server.
    if (this.formController) {
      this.formController.onChatWillOpen?.({ creativeId })
      resetFormTopic(this.formController)
    }
    // Switching creatives reuses the context controller. Clear its previous
    // creative synchronously so a slow topic load cannot leave stale context
    // controls interactive under the new creative title.
    this.contextsController?.onChatWillOpen?.({ creativeId })
    // Participant rows can insert mentions, so clear them before the same topic
    // await rather than leaving the previous creative's popup interactive.
    this.presenceController?.onChatWillOpen?.({ creativeId })
    // Pre-set creativeId on list controller BEFORE loading topics.
    // Topics loading triggers a change event that list controller handles.
    // Without this, list controller still holds the previous creative's ID
    // and would fetch comments for the wrong creative (race condition).
    //
    // Also suppress topic-change-triggered loads during topic initialization.
    // Without this, the topic change event fires loadInitialComments() before
    // onPopupOpened sets highlightAfterLoad, causing a race where the non-highlight
    // load can overwrite the deep-link highlight load.
    const suppressedListController = this.listController
    if (suppressedListController) {
      suppressedListController.creativeId = creativeId
      suppressedListController.suppressTopicChangeLoad = true
    }

    // Load topics first to establish context
    try {
      if (this.topicsController) {
        await this.topicsController.onPopupOpened({ creativeId })
      }
    } catch (error) {
      if (openGeneration === this.openGeneration && suppressedListController) {
        suppressedListController.suppressTopicChangeLoad = false
      }
      throw error
    }

    if (openGeneration !== this.openGeneration) return false

    if (suppressedListController) {
      suppressedListController.suppressTopicChangeLoad = false
    }

    this.formController?.onPopupOpened({ creativeId, canComment, ...focusOptions })
    if (this.listController) {
      const topicId = this.topicsController ? this.topicsController.currentTopicId : undefined
      this.listController.onPopupOpened({ creativeId, highlightId, topicId })
    }
    if (this.presenceController) {
      this.presenceController.onPopupOpened({ creativeId })
    }
    if (this.contextsController) {
      this.contextsController.onPopupOpened({ creativeId })
    }
    this.loopStatusController?.onPopupOpened({ creativeId })
    return true
  }

  close({ cleanHistory = true } = {}) {
    if (this.isDocked() && !this.isFullscreen()) {
      this.toggleDocked()
      return
    }

    if (cleanHistory && this.mobileHistory.close()) return

    this.openGeneration += 1

    this.closeChildControllers()
    this.dispatchPopupClosed()

    this._exitFullscreenState()

    clearChatActiveRow()
    this._hideNavDropdown()
    this._releaseWakeLock()

    this.element.style.display = 'none'
    this.element.classList.remove('open', 'editor-behind')
    this.element.style.width = ''
    this.element.style.height = ''
    this.element.style.left = ''
    this.element.style.right = ''
    this.element.style.top = ''
    this.element.style.bottom = ''
    this.element.style.position = ''
    delete this.element.dataset.resized
  }

  _exitFullscreenState() {
    this.fullscreen.exitState({ updateUrl: !this.mobileFullscreen })
    this.mobileFullscreen = false
  }

  closeChildControllers() {
    this.presenceController?.onPopupClosed()
    this.formController?.onPopupClosed()
    this.listController?.onPopupClosed()
    this.topicsController?.onPopupClosed()
    this.contextsController?.onPopupClosed()
    this.loopStatusController?.onPopupClosed()
  }

  dispatchPopupClosed() {
    this.element.dispatchEvent(new CustomEvent('comments-popup:closed', {
      bubbles: true,
      detail: {
        badgeContainer: this.element.querySelector('[data-integration-badges]')
      }
    }))
  }

  prepareSize() {
    if (this.isDocked()) return

    const stored = window.localStorage.getItem(layout.SIZE_STORAGE_KEY)
    if (!stored) return
    try {
      const parsed = JSON.parse(stored)
      if (parsed.width) this.element.style.width = parsed.width
      if (parsed.height) {
        this.element.style.height = parsed.height
      }
    } catch (error) {
      console.warn('Failed to parse comments popup size', error)
    }
  }

  showPopup(...args) { return layout.showPopup(this, ...args) }

  isFullscreen() {
    return this.element.dataset.fullscreen === 'true'
  }

  get _savedStyles() {
    return this.fullscreen?.savedStyles
  }

  set _savedStyles(value) {
    if (this.fullscreen) this.fullscreen.savedStyles = value
  }

  get _previousUrl() {
    return this.fullscreen?.previousUrl
  }

  set _previousUrl(value) {
    if (this.fullscreen) this.fullscreen.previousUrl = value
  }

  isMobile() {
    return window.innerWidth <= 600
  }

  isDocked() {
    return this.element.dataset.docked === 'true' && this.dockedMediaQuery?.matches === true
  }

  saveDockedChat() {
    saveDockedChat(this)
  }

  enterDockedMode(options) {
    enterDockedMode(this, options)
  }

  handleDockedMediaChange(event) { return layout.handleDockedMediaChange(this, event) }
  toggleDocked() { return layout.toggleDocked(this) }
  expandDocked(...args) { return layout.expandDocked(this, ...args) }
  syncDockedUI() { return layout.syncDockedUI(this) }
  updatePosition() { return layout.updatePosition(this) }
  startResize(event, direction) { return layout.startResize(this, event, direction) }
  handleResizeMove(event) { return layout.handleResizeMove(this, event) }
  handleResizeStop() { return layout.handleResizeStop(this) }
  handleTouchStart(event) { return layout.handleTouchStart(this, event) }
  handleTouchEnd(event) { return layout.handleTouchEnd(this, event) }
  handleCloseButtonTouchStart(event) { return layout.handleCloseButtonTouchStart(this, event) }
  handleCloseButtonTouchEnd(event) { return layout.handleCloseButtonTouchEnd(this, event) }

  handleOnline() {
    // Coming back online is a real state change: always refetch, even if a
    // focus/visibility resync just ran (that one probably failed offline).
    resumeResync(this, { force: true })
  }

  handleWindowFocus() {
    resumeResync(this)
  }

  handleVisibilityChange() {
    if (document.hidden) return
    resumeResync(this)
    if (this.element.style.display === 'flex') {
      // Re-acquire wake lock — released automatically when tab loses visibility
      this._syncWakeLock()
    }
  }

  // Prevent wheel events on the popup from scrolling the background creative list
  handlePopupWheel(event) {
    if (this.isFullscreen()) return // fullscreen already blocks body scroll via CSS

    // Don't interfere with scroll inside overlays (e.g., share modal)
    if (event.target.closest('#share-creative-modal')) return

    // Allow scroll inside any independently scrollable child element.
    // Walk up from the event target to find any element (other than the main
    // comments list, which is handled below) that can scroll on its own.
    const { element: scrollableChild, axis } = this._findScrollableAncestor(event.target, event)
    if (scrollableChild) {
      if (axis === 'x') {
        // Horizontal scroll — check left/right boundaries
        const { scrollLeft, scrollWidth, clientWidth } = scrollableChild
        const isScrollingRight = event.deltaX > 0
        const atLeft = scrollLeft <= 0
        const atRight = scrollLeft + clientWidth >= scrollWidth - 1

        if ((isScrollingRight && atRight) || (!isScrollingRight && atLeft)) {
          event.preventDefault()
        }
      } else {
        // Vertical scroll — check top/bottom boundaries
        const { scrollTop, scrollHeight, clientHeight } = scrollableChild
        const isScrollingDown = event.deltaY > 0
        const atTop = scrollTop <= 0
        const atBottom = scrollTop + clientHeight >= scrollHeight - 1

        if ((isScrollingDown && atBottom) || (!isScrollingDown && atTop)) {
          event.preventDefault()
        }
      }
      return
    }

    if (!this.hasListTarget) {
      event.preventDefault()
      return
    }

    const { scrollTop, scrollHeight, clientHeight } = this.listTarget
    const isScrollingDown = event.deltaY > 0
    const atTop = scrollTop <= 0
    const atBottom = scrollTop + clientHeight >= scrollHeight - 1

    // If the scrollable area has no overflow, or we're at the boundary, block propagation
    if (scrollHeight <= clientHeight) {
      event.preventDefault()
      return
    }

    // At boundaries, prevent the event from reaching the background
    if ((isScrollingDown && atBottom) || (!isScrollingDown && atTop)) {
      event.preventDefault()
    }
  }

  // Enter fullscreen immediately without animation (for auto-fullscreen on page load)
  _enterFullscreenImmediate() {
    this.fullscreen.enterImmediate()
  }

  toggleFullscreen() {
    if (this.mobileFullscreen) {
      this._exitFullscreenState()
    } else if (this.mobileHistory.ownsEntry) {
      this.mobileFullscreen = true
      this.fullscreen.enterImmediate()
    } else {
      this.fullscreen.toggle()
    }
  }

  handlePopState = (event) => {
    this.fullscreen.handlePopState(event)
  }

  _syncFullscreenUI(entering) {
    if (this.hasFullscreenIconTarget) {
      this.fullscreenIconTarget.style.display = entering ? 'none' : ''
    }
    if (this.hasExitFullscreenIconTarget) {
      this.exitFullscreenIconTarget.style.display = entering ? '' : 'none'
    }
    if (this.hasLeftHandleTarget) {
      this.leftHandleTarget.style.display = entering || this.isDocked() ? 'none' : ''
    }
    if (this.hasRightHandleTarget) {
      this.rightHandleTarget.style.display = entering || this.isDocked() ? 'none' : ''
    }
    if (this.hasCloseButtonTarget) {
      this.closeButtonTarget.style.display = entering ? 'none' : ''
    }
    if (this.hasFullscreenButtonTarget) {
      const label = entering
        ? (this.element.dataset.exitFullscreenLabel || 'Exit full screen')
        : (this.element.dataset.fullscreenLabel || 'Full screen')
      this.fullscreenButtonTarget.setAttribute('aria-label', label)
    }
    if (!entering) this.syncDockedUI()
  }

  commentIdFromUrl() {
    const params = new URLSearchParams(window.location.search)
    let commentId = params.get('comment_id')
    if (!commentId) {
      const pathCommentMatch = window.location.pathname.match(/\/creatives\/\d+\/comments\/(\d+)/)
      if (pathCommentMatch) {
        commentId = pathCommentMatch[1]
      }
    }
    if (!commentId) {
      const hashMatch = window.location.hash.match(/comment_(\d+)/)
      if (hashMatch) {
        commentId = hashMatch[1]
      }
    }

    return commentId || undefined
  }

  openFromUrl() {
    openFromUrl(this)
  }

  clearPendingOpenFromUrl() {
    clearPendingOpenFromUrl(this)
  }

  // Walk up from the target element to find the nearest scrollable ancestor
  // that is NOT the main comments list (which has its own scroll handling).
  // Detects both vertical and horizontal scrollable elements.
  // Returns { element, axis } or { element: null, axis: null }.
  _findScrollableAncestor(target, event) {
    let el = target
    const listEl = this.hasListTarget ? this.listTarget : null
    const dominantAxis = Math.abs(event.deltaX) > Math.abs(event.deltaY) ? 'x' : 'y'

    while (el && el !== this.element) {
      // Skip the main comments list — it's handled separately
      if (el === listEl) return { element: null, axis: null }

      // Cheap size checks first to avoid expensive getComputedStyle calls
      const hasOverflowY = el.scrollHeight > el.clientHeight
      const hasOverflowX = el.scrollWidth > el.clientWidth

      if (hasOverflowY || hasOverflowX) {
        const style = getComputedStyle(el)

        if (dominantAxis === 'x' && hasOverflowX) {
          const scrollableX = style.overflowX === 'auto' || style.overflowX === 'scroll'
          if (scrollableX) return { element: el, axis: 'x' }
        }

        if (dominantAxis === 'y' && hasOverflowY) {
          const scrollableY = style.overflowY === 'auto' || style.overflowY === 'scroll'
          if (scrollableY) return { element: el, axis: 'y' }
        }
      }

      el = el.parentElement
    }
    return { element: null, axis: null }
  }

  navigateBack() { return navigation.navigateBack(this) }
  navigateForward() { return navigation.navigateForward(this) }
  showRecentChats(event) { return navigation.showRecentChats(this, event) }
  handleDropdownOutsideClick(event) { return navigation.handleDropdownOutsideClick(this, event) }

  handleChatNavKeydown(event) {
    // Only when popup is visible
    if (this.element.style.display !== 'flex') return
    if (event.altKey && event.key === 'ArrowLeft') {
      event.preventDefault()
      this.navigateBack()
    } else if (event.altKey && event.key === 'ArrowRight') {
      event.preventDefault()
      this.navigateForward()
    } else if ((event.ctrlKey || event.metaKey) && event.key === 'a') {
      // Ctrl+A / Cmd+A: select all messages — but only when not typing in an input
      const tag = document.activeElement?.tagName
      if (tag === 'TEXTAREA' || tag === 'INPUT' || document.activeElement?.isContentEditable) return
      if (!this.element.contains(document.activeElement) && document.activeElement !== document.body) return
      event.preventDefault()
      this.listController?.selectAll()
    }
  }

  _navigateToEntry(...args) { return navigation._navigateToEntry(this, ...args) }
  _updateNavButtons() { return navigation._updateNavButtons(this) }
  _setupNavLongPress() { return navigation._setupNavLongPress(this) }
  _clearLongPressTimer() { return navigation._clearLongPressTimer(this) }

  typingIndicatorTargetConnected(element) {
    this._addSwipeListeners(element)
  }

  typingIndicatorTargetDisconnected(element) {
    this._removeSwipeListeners(element)
  }

  _addSwipeListeners(el) {
    el.addEventListener('touchstart', this.handleHeaderTouchStart, { passive: true })
    el.addEventListener('touchend', this.handleHeaderTouchEnd)
  }

  _removeSwipeListeners(el) {
    el.removeEventListener('touchstart', this.handleHeaderTouchStart)
    el.removeEventListener('touchend', this.handleHeaderTouchEnd)
  }

  handleHeaderTouchStart = (event) => {
    if (event.touches.length !== 1) return
    this._headerSwipeStartX = event.touches[0].clientX
    this._headerSwipeStartY = event.touches[0].clientY
  }

  handleHeaderTouchEnd = (event) => {
    if (this._headerSwipeStartX === null) return
    const dx = event.changedTouches[0].clientX - this._headerSwipeStartX
    const dy = event.changedTouches[0].clientY - this._headerSwipeStartY
    this._headerSwipeStartX = null
    this._headerSwipeStartY = null

    // Must be horizontal (dx > dy) and at least 40px
    if (Math.abs(dx) < 40 || Math.abs(dx) < Math.abs(dy)) return

    if (dx < 0) {
      // Swipe left → next chat
      this.navigateForward()
    } else {
      // Swipe right → previous chat
      this.navigateBack()
    }
  }

  _i18n(key) { return navigation._i18n(this, key) }
  _hideNavDropdown() { return navigation._hideNavDropdown(this) }
  _shouldHoldWakeLock() { return wakeLock._shouldHoldWakeLock(this) }
  _syncWakeLock() { return wakeLock._syncWakeLock(this) }
  _requestWakeLock() { return wakeLock._requestWakeLock(this) }
  _releaseWakeLock() { return wakeLock._releaseWakeLock(this) }
}
