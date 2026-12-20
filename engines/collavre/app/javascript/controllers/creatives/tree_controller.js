import { takeTreeRequest } from '../../creatives/tree_initial_request'
import { deferOffscreenRows } from '../../creatives/tree_first_paint'
import { workspaceScrollRestoration } from '../../lib/workspace_scroll_restoration'
import { advanceTreePage, createLoadMoreIndicator, createTreeSentinel, markPendingBranch, nextTreeRequest, treeHeaders } from '../../creatives/tree_pagination'
import { applyPendingCreativeSyncData } from '../../modules/pending_creative_sync'
import { ReloadableTree } from '../../creatives/tree_reload'
import { renderCreativeTree, appendCreativeNodes, dispatchCreativeTreeUpdated } from '../../creatives/tree_renderer'
import { parseEmojis } from '../../utils/emoji_parser'
import {
  hideTreeEmptyState,
  restoreTreeEmptyState,
  PAGINATION_PENDING_ATTRIBUTE,
} from '../../modules/creative_tree_empty_state'
import { listenForTreeReloads } from '../../creatives/tree_reload_events'
import {
  captureCreativeTreeViewState,
  restoreCreativeTreeViewState,
} from '../../creatives/tree_view_state'

const TREE_RETRY_DELAYS_MS = [200, 600]

export default class extends ReloadableTree {
  static values = {
    url: String,
    // Neither fallback is an HTML string any more: showEmptyState() clones the
    // server-rendered <template>, and the load-error fallback is a bare
    // translated sentence the client wraps in a <p> itself. Reading markup back
    // out of a data attribute and assigning it is an innerHTML sink as far as
    // CodeQL (js/xss-through-dom) is concerned, and neither needs to be one.
    errorText: String,
    // Accessible name for a loading placeholder built by this controller.
    // Renderers that do not provide a translated server placeholder must pass
    // this value so extensions cannot expose a hardcoded label in another locale.
    loadingText: String,
  }

  connect() {
    this.abortController = null
    this.loadingIndicator = null
    this._editing = false
    this._reloadHoldCount = 0
    this._pendingBranches = new Map()
    this._pagination = null
    this._sentinel = null
    this._sentinelObserver = null
    this._loadingMore = false
    this._loadMoreAbort = null
    this._loadMoreIndicator = null
    this._pendingViewState = null
    this._pendingCronMessageDrafts = null
    this._viewRestoreGeneration = 0
    this.handleResize = this.updateAlignmentOffset.bind(this)
    this.handleTreeUpdated = () => this.queueAlignmentUpdate()
    this._handleEditStart = () => { this._editing = true }
    this._handleEditStop = () => {
      this._editing = false
      // Apply any pending sync data that was deferred while editing
      this._applyPendingSyncData()
      this._drainPendingReload()
    }
    document.documentElement.classList.remove('creative-alignment-ready')
    if (this.element.dataset.partialTree) {
      this._restorePagination()
    } else if (!this.hasCachedContent()) {
      this.load()
    }
    this.queueAlignmentUpdate()
    window.addEventListener('resize', this.handleResize)
    this.element.addEventListener('creative-tree:updated', this.handleTreeUpdated)
    document.addEventListener('creative-editing:start', this._handleEditStart)
    document.addEventListener('creative-editing:stop', this._handleEditStop)
    this._stopReloadEvents = listenForTreeReloads({
      reload: reason => this.requestReload(reason),
      release: () => this._drainPendingReload(),
      hasCursor: () => Boolean(this.element.dataset.partialTree),
      invalidateCursor: () => this._teardownPagination(),
    })
    this._setupArchiveToggle()
  }

  disconnect() {
    this._viewRestoreGeneration += 1
    this.abortController?.abort()
    this.abortController = null
    if (this._retryTimer) {
      clearTimeout(this._retryTimer)
      this._retryTimer = null
    }
    window.removeEventListener('resize', this.handleResize)
    this.element.removeEventListener('creative-tree:updated', this.handleTreeUpdated)
    document.removeEventListener('creative-editing:start', this._handleEditStart)
    document.removeEventListener('creative-editing:stop', this._handleEditStop)
    this._stopReloadEvents()
    this._teardownPagination()
    if (this._debouncedLoadTimer) clearTimeout(this._debouncedLoadTimer)
    if (this._archiveToggleHandler) {
      document.getElementById('toggle-archived-btn')?.removeEventListener('click', this._archiveToggleHandler)
      document.getElementById('toggle-archived-btn-mobile')?.removeEventListener('click', this._archiveToggleHandler)
    }
  }

  _setupArchiveToggle() {
    const btn = document.getElementById('toggle-archived-btn')
    const mobileBtn = document.getElementById('toggle-archived-btn-mobile')
    if (!btn && !mobileBtn) return

    this._showingArchived = false

    const toggle = () => {
      this._showingArchived = !this._showingArchived

      // Update button (now a labeled overflow-menu item)
      if (btn) {
        btn.classList.toggle('active', this._showingArchived)
        const label = this._showingArchived ? (btn.dataset.hideText || '') : (btn.dataset.showText || '')
        btn.title = label
        // Update visible text while preserving the icon span
        const iconSpan = btn.querySelector('span')
        if (iconSpan) btn.replaceChildren(iconSpan, ' ', label)
        else btn.textContent = label
      }

      // Update mobile button text (legacy, kept for backward compat)
      if (mobileBtn) {
        const label = this._showingArchived ? (mobileBtn.dataset.hideText || '') : (mobileBtn.dataset.showText || '')
        const iconSpan = mobileBtn.querySelector('span')
        if (iconSpan) mobileBtn.replaceChildren(iconSpan, ' ', label)
        else mobileBtn.textContent = label
      }

      const url = new URL(this.urlValue, window.location.origin)
      if (this._showingArchived) {
        url.searchParams.set('show_archived', 'true')
      } else {
        url.searchParams.delete('show_archived')
      }
      this.urlValue = url.pathname + url.search
      this.element.replaceChildren()
      delete this.element.dataset.loaded
      this.load()
    }

    this._archiveToggleHandler = toggle
    if (btn) btn.addEventListener('click', toggle)
    if (mobileBtn) mobileBtn.addEventListener('click', toggle)
  }

  _applyPendingSyncData() {
    applyPendingCreativeSyncData(this.element)
  }

  load({ preserveView = false } = {}) {
    if (!this.hasUrlValue) return

    const viewRestoreGeneration = this._viewRestoreGeneration + 1
    this._viewRestoreGeneration = viewRestoreGeneration

    // A superseding preserved load starts after the first load replaced the tree
    // with its loading placeholder. Keep the state captured from the real rows;
    // capturing the placeholder would overwrite it with empty expansion/focus.
    // A saved selection or expansion may be beyond the first cursor page.
    this._preserveView = preserveView || workspaceScrollRestoration.isRestoring()
    this._pendingViewState = preserveView
      ? (this._pendingViewState || captureCreativeTreeViewState(this.element))
      : null
    this._pendingCronMessageDrafts = preserveView
      ? new Map([
        ...(this._pendingCronMessageDrafts || []),
        ...this.captureCronMessageDrafts(),
      ])
      : null

    // A fresh load replaces the whole list (filter change, archive toggle, sync
    // refetch), so any active load-more session is stale — tear it down before
    // re-rendering page 1.
    this._teardownPagination()

    this.abortController?.abort()
    const initial = takeTreeRequest(this.element, this.urlValue, this._preserveView)
    this._prepareRequest(initial)
    this._retryCount = 0
    this.showLoadingIndicator()
    this._fetchTree(viewRestoreGeneration, initial?.response)
  }

  _fetchTree(viewRestoreGeneration, initial) {
    if (viewRestoreGeneration !== this._viewRestoreGeneration) return

    this._treeRequest(initial)
      .then((response) => {
        if (!response.ok) throw new Error(`Failed to load creatives: ${response.status}`)
        return response.json()
      })
      .then((data) => {
        if (viewRestoreGeneration !== this._viewRestoreGeneration) return
        this.hideLoadingIndicator()
        if (viewRestoreGeneration === 1 && (data?.pagination?.next_cursor || data?.pagination?.branches?.length)) {
          deferOffscreenRows(this.element, this.abortController.signal)
        }
        return this.renderData(data, viewRestoreGeneration)
      })
      .catch((error) => {
        if (error.name === 'AbortError' || viewRestoreGeneration !== this._viewRestoreGeneration) return
        // Transient network failures (ERR_NETWORK_CHANGED, offline blips, VPN
        // toggles) surface as TypeError "Failed to fetch". Retry briefly so a
        // momentary network event doesn't leave the user with an empty tree.
        if (this._isTransientNetworkError(error) && this._retryCount < TREE_RETRY_DELAYS_MS.length) {
          const delay = TREE_RETRY_DELAYS_MS[this._retryCount]
          this._retryCount += 1
          this._retryTimer = setTimeout(() => this._fetchTree(viewRestoreGeneration), delay)
          return
        }
        console.error(error)
        this.hideLoadingIndicator()
        this.showErrorState()
      })
  }

  _isTransientNetworkError(error) {
    return error instanceof TypeError && /fetch|network/i.test(error.message || '')
  }

  async renderData(data, viewRestoreGeneration = this._viewRestoreGeneration) {
    const nodes = Array.isArray(data?.creatives) ? data.creatives : []
    const viewState = this._pendingViewState
    const cronMessageDrafts = this._pendingCronMessageDrafts
    const isCurrent = () => viewRestoreGeneration === this._viewRestoreGeneration

    if (nodes.length === 0) {
      this.showEmptyState()
      dispatchCreativeTreeUpdated(this.element)
      await restoreCreativeTreeViewState(this.element, viewState, { isCurrent })
      if (isCurrent() && this._pendingViewState === viewState) this._pendingViewState = null
      if (isCurrent() && this._pendingCronMessageDrafts === cronMessageDrafts) {
        this._pendingCronMessageDrafts = null
      }
      return
    }

    renderCreativeTree(this.element, nodes)
    markPendingBranch(this.element, data.pagination)
    await this.waitForCreativeTreeRows()
    if (!isCurrent()) return
    const deferredCronMessageDrafts = this.restoreCronMessageDrafts(cronMessageDrafts)
    if (this._pendingCronMessageDrafts === cronMessageDrafts) {
      this._pendingCronMessageDrafts = deferredCronMessageDrafts
    }
    this.markContentLoaded()
    dispatchCreativeTreeUpdated(this.element)
    this.queueAlignmentUpdate()
    this._setupPagination(data?.pagination)
    await restoreCreativeTreeViewState(this.element, viewState, { isCurrent })
    if (!isCurrent()) return
    await this.waitForCreativeTreeRows()
    if (!isCurrent()) return
    const remainingCronMessageDrafts = this.restoreCronMessageDrafts(deferredCronMessageDrafts)
    if (this._pendingCronMessageDrafts === deferredCronMessageDrafts) {
      this._pendingCronMessageDrafts = this._pagination?.has_more
        ? remainingCronMessageDrafts
        : null
    }
    if (isCurrent() && this._pendingViewState === viewState) this._pendingViewState = null
  }

  waitForCreativeTreeRows() {
    return Promise.all(
      Array.from(
        this.element.querySelectorAll('creative-tree-row'),
        row => row.updateComplete
      )
    )
  }

  captureCronMessageDrafts() {
    const drafts = new Map()
    this.element.querySelectorAll('[data-cron-key]').forEach(task => {
      const input = task.querySelector('[data-cron-badge-target="messageInput"]')
      if (input && input.value !== input.dataset.cronSavedMessage) {
        drafts.set(task.dataset.cronKey, input.value)
      }
    })
    return drafts
  }

  restoreCronMessageDrafts(drafts) {
    if (!drafts) return null

    const deferredDrafts = new Map(drafts)

    this.element.querySelectorAll('[data-cron-key]').forEach(task => {
      if (!drafts.has(task.dataset.cronKey)) return

      const input = task.querySelector('[data-cron-badge-target="messageInput"]')
      if (!input) return

      input.value = drafts.get(task.dataset.cronKey)
      deferredDrafts.delete(task.dataset.cronKey)
    })

    return deferredDrafts.size > 0 ? deferredDrafts : null
  }

  // Turbo clones the sentinel but not its observer. Keeping the cursor on
  // the sentinel also discards it when a mutation invalidates pagination.
  _restorePagination() {
    const sentinel = this.element.querySelector(':scope > .creative-chats-load-sentinel')
    const saved = sentinel?.dataset.treePagination
    sentinel?.remove()
    this.element.querySelector(':scope > .creative-chats-load-more')?.remove()
    let pagination
    try {
      pagination = JSON.parse(saved || 'null')
    } catch {
      // An unreadable snapshot needs the same full load as an older snapshot.
    }
    const resumable = pagination?.has_more && (pagination.next_cursor || pagination.branches?.length)
    if (!resumable || typeof IntersectionObserver === 'undefined' || !this.hasCachedContent()) {
      return this.load({ preserveView: true })
    }
    this._setupPagination(pagination)
  }

  _setupPagination(pagination) {
    this._teardownPagination()
    this._pagination = pagination || null
    if ((pagination?.next_cursor || pagination?.branches?.length) && pagination.has_more) this.element.dataset.partialTree = 'true'
    else delete this.element.dataset.partialTree
    if (!this._pagination || !this._pagination.has_more) return
    if (typeof IntersectionObserver === 'undefined') return
    // Deleting every rendered row does not empty the feed while further pages are
    // queued, so suppress the empty-state placeholder until the last page lands.
    this.element.setAttribute(PAGINATION_PENDING_ATTRIBUTE, 'true')
    this._createSentinel()
  }

  _createSentinel() {
    const { sentinel, observer } = createTreeSentinel(this.element, () => this._loadMore())
    sentinel.dataset.treePagination = JSON.stringify(this._pagination)
    this._sentinel = sentinel
    this._sentinelObserver = observer
  }

  _loadMore() {
    if (this._loadingMore) return
    const { target, url: nextUrl } = nextTreeRequest(this.element, this.urlValue, this._pagination)
    if (!target) return this.requestReload()
    if (!nextUrl) return

    this._loadingMore = true
    this._showLoadMoreIndicator()

    // Tie this request to an AbortController so a fresh load() / teardown (filter
    // change, archive toggle, sync refetch, disconnect) cancels an in-flight
    // page fetch. Without this the stale promise could append rows for a
    // different urlValue into the freshly rendered list and resurrect the
    // pagination state via _repositionSentinel().
    if (this._loadMoreAbort) this._loadMoreAbort.abort()
    this._loadMoreAbort = new AbortController()
    const signal = this._loadMoreAbort.signal

    fetch(nextUrl, { headers: treeHeaders(), signal })
      .then((response) => {
        if (!response.ok) throw new Error(`Failed to load more creatives: ${response.status}`)
        return response.json()
      })
      .then(async (data) => {
        if (signal.aborted) return
        this._hideLoadMoreIndicator()
        const nodes = Array.isArray(data?.creatives) ? data.creatives : []
        if (!this.element.contains(target)) return this.requestReload()
        delete target.dataset.pendingChildren
        if (nodes.length > 0) {
          // Belt and braces alongside the pagination-pending guard: a placeholder
          // that slipped through must never sit above the rows being appended.
          hideTreeEmptyState(this.element)
          appendCreativeNodes(target, nodes)
          await this.waitForCreativeTreeRows()
          if (signal.aborted) return
          this._pendingCronMessageDrafts = this.restoreCronMessageDrafts(
            this._pendingCronMessageDrafts
          )
          dispatchCreativeTreeUpdated(this.element)
          this.queueAlignmentUpdate()
        }
        this._loadingMore = false
        this._pagination = advanceTreePage(this._pagination, data)
        if (this._pagination && this._pagination.has_more) {
          this._repositionSentinel()
        } else {
          this._pendingCronMessageDrafts = null
          delete this.element.dataset.partialTree
          this._teardownPagination()
          // Last page in, and the rows that were on screen when it was requested
          // may since have been deleted. Nothing is pending any more, so an empty
          // container now genuinely is an empty feed.
          restoreTreeEmptyState(this.element)
        }
      })
      .catch((error) => {
        if (error.name === 'AbortError') return
        console.error(error)
        this._hideLoadMoreIndicator()
        this._loadingMore = false
        // Leave the sentinel in place so a later scroll can retry the page.
      })
  }

  _repositionSentinel() {
    // New rows were appended after the sentinel; move it back to the tail so it
    // keeps trailing the list and can trigger the following page.
    if (this._sentinel && this._sentinel.parentNode === this.element) {
      this._sentinel.dataset.treePagination = JSON.stringify(this._pagination)
      this.element.appendChild(this._sentinel)
      // A short page (or collapsed branch) may leave the sentinel in view.
      this._sentinelObserver.disconnect()
      this._sentinelObserver.observe(this._sentinel)
    } else {
      this._createSentinel()
    }
  }

  _teardownPagination() {
    this.element.removeAttribute(PAGINATION_PENDING_ATTRIBUTE)
    this._loadMoreAbort?.abort()
    this._loadMoreAbort = null
    this._sentinelObserver?.disconnect()
    this._sentinelObserver = null
    this._sentinel?.remove()
    this._sentinel = null
    this._pagination = null
    this._loadingMore = false
    this._hideLoadMoreIndicator()
  }

  _showLoadMoreIndicator() {
    if (this._loadMoreIndicator) return
    const indicator = createLoadMoreIndicator()
    this.element.appendChild(indicator)
    this._loadMoreIndicator = indicator
  }

  _hideLoadMoreIndicator() {
    if (this._loadMoreIndicator && this._loadMoreIndicator.parentNode) {
      this._loadMoreIndicator.remove()
    }
    this._loadMoreIndicator = null
  }

  showEmptyState() {
    delete this.element.dataset.partialTree
    // The placeholder comes from the server-rendered <template> rather than an
    // HTML string on a data attribute: no innerHTML sink, and the button_to CSRF
    // token in the "request permission" variant survives.
    this.element.replaceChildren()
    restoreTreeEmptyState(this.element)
    this.markContentLoaded()
    document.documentElement.classList.add('creative-alignment-ready')
  }

  // Distinct from showEmptyState(): used when the tree fetch itself fails
  // (non-2xx, JSON parse failure, or a non-transient network error after
  // retries are exhausted). The request never actually confirmed the tree is
  // empty, so this must NOT render the Add/Import creation CTAs — a workspace
  // that genuinely has creatives would otherwise look empty and invite
  // duplicate creation.
  showErrorState() {
    this.element.replaceChildren()
    if (this.hasErrorTextValue && this.errorTextValue) {
      const message = document.createElement('p')
      message.className = 'creative-tree-error'
      message.style.textAlign = 'center'
      message.textContent = this.errorTextValue
      this.element.appendChild(message)
    }
    this.markContentLoaded('error')
    document.documentElement.classList.add('creative-alignment-ready')
  }

  showLoadingIndicator() {
    if (!this.loadingIndicator) {
      // The first load's placeholder is already in the DOM: index.html.erb renders
      // it inside #creatives so the initial paint says "loading" rather than
      // flashing the empty state until Stimulus boots. Adopt that node instead of
      // building a replacement — swapping it out would blank the container for a
      // frame, which is the flicker this whole arrangement exists to avoid.
      this.loadingIndicator =
        this.element.querySelector(':scope > [data-creatives-tree-loading]') || this.buildLoadingIndicator()
    }
    this.clearLoadedState()
    // replaceChildren over `innerHTML = ''` + appendChild: the adopted placeholder
    // is a child of the container, so wiping first would detach the very node
    // being re-inserted.
    this.element.replaceChildren(this.loadingIndicator)
    this.startAnimation()
  }

  buildLoadingIndicator() {
    const indicator = document.createElement('div')
    indicator.className = 'creative-tree-loading-placeholder'
    indicator.setAttribute('data-creatives-tree-loading', '')
    indicator.setAttribute('role', 'status')
    indicator.setAttribute('aria-live', 'polite')
    indicator.setAttribute('aria-label', this.loadingLabel())
    indicator.innerHTML = `
      <span class="creative-loading-indicator" aria-hidden="true">
        <span class="creative-loading-dot">.</span>
        <span class="creative-loading-dot">.</span>
        <span class="creative-loading-dot">.</span>
      </span>
    `
    return indicator
  }

  loadingLabel() {
    if (this.hasLoadingTextValue && this.loadingTextValue) return this.loadingTextValue
    throw new Error(
      'creatives--tree requires a translated loadingText value when no server loading placeholder is present',
    )
  }

  hideLoadingIndicator() {
    this.stopAnimation()
    if (this.loadingIndicator && this.loadingIndicator.parentNode === this.element) {
      this.element.removeChild(this.loadingIndicator)
    }
  }

  startAnimation() {
    if (this.animationInterval) return

    const style = getComputedStyle(document.body)
    let emojiString = style.getPropertyValue('--creative-loading-emojis').replace(/"/g, '').trim()

    if (!emojiString) {
      const rootStyle = getComputedStyle(document.documentElement)
      emojiString = rootStyle.getPropertyValue('--creative-loading-emojis').replace(/"/g, '').trim()
    }

    const emojis = parseEmojis(emojiString)

    let emojiIndex = 0
    let frame = 0 // 0: ..., 1: ..E, 2: .E., 3: E..

    const updateDots = () => {
      if (!this.loadingIndicator) return
      const dots = this.loadingIndicator.querySelectorAll('.creative-loading-dot')
      if (dots.length !== 3) return

      const currentEmoji = emojis[emojiIndex]

      switch (frame) {
        case 0:
          dots[0].textContent = '.'
          dots[1].textContent = '.'
          dots[2].textContent = '.'
          break
        case 1:
          dots[0].textContent = '.'
          dots[1].textContent = '.'
          dots[2].textContent = currentEmoji
          break
        case 2:
          dots[0].textContent = '.'
          dots[1].textContent = currentEmoji
          dots[2].textContent = '.'
          break
        case 3:
          dots[0].textContent = currentEmoji
          dots[1].textContent = '.'
          dots[2].textContent = '.'
          break
      }

      frame++
      if (frame > 3) {
        frame = 0
        emojiIndex = (emojiIndex + 1) % emojis.length
      }
    }

    this.animationInterval = setInterval(updateDots, 120)
    updateDots() // Initial call
  }

  stopAnimation() {
    if (this.animationInterval) {
      clearInterval(this.animationInterval)
      this.animationInterval = null
    }
  }

  hasCachedContent() {
    if (this.element.dataset.loaded !== 'true') return false
    return Boolean(this.element.querySelector('creative-tree-row') || this.element.innerHTML.trim() !== '')
  }

  markContentLoaded(state = 'success') {
    this.element.dataset.loadState = state
    this.element.dataset.loaded = 'true'
  }

  clearLoadedState() {
    delete this.element.dataset.loadState
    delete this.element.dataset.loaded
  }

  updateAlignmentOffset() {
    const actionsRow = document.querySelector('.creative-actions-row')
    const title = document.querySelector('.page-title')
    if (!actionsRow && !title) return false

    const content = this.element.querySelector('.creative-tree .creative-content')
    if (!content) return false

    const parent = (actionsRow || title)?.parentElement
    if (!parent) return false

    const contentRect = content.getBoundingClientRect()
    const parentRect = parent.getBoundingClientRect()
    const offset = Math.max(0, Math.round(contentRect.left - parentRect.left))
    document.documentElement.style.setProperty('--creative-row-text-offset', `${offset}px`)
    document.documentElement.classList.add('creative-alignment-ready')
    return true
  }

  queueAlignmentUpdate(retries = 5) {
    if (retries <= 0) return
    requestAnimationFrame(() => {
      const updated = this.updateAlignmentOffset()
      if (!updated) {
        setTimeout(() => this.queueAlignmentUpdate(retries - 1), 100)
      }
    })
  }
}
