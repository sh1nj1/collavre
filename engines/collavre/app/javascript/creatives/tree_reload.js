import { deferOffscreenRows } from './tree_first_paint'
import { fetchTree } from './tree_snapshot'
import { treeHeaders } from './tree_pagination'
import { Controller } from '@hotwired/stimulus'
import { hasPendingCreativeSaves } from '../modules/pending_creative_sync'

const TREE_RETRY_DELAYS_MS = [200, 600]

// Coordinates whole-tree and branch refreshes around edits, saves and reload holds.
export class ReloadableTree extends Controller {
  _prepareRequest(initial) {
    // A fresh request already covers changes queued before it. A speculative
    // request may be older than the invalidation, so keep its follow-up.
    if (!initial && this._debouncedLoadTimer) {
      clearTimeout(this._debouncedLoadTimer)
      this._debouncedLoadTimer = null
      this._debouncedPreserveView = false
    }
    this._reconnectOnly = undefined
    this.abortController = initial?.controller || new AbortController()
  }

  _treeRequest(initial) {
    const request = initial || fetchTree(this.urlValue, {
      headers: treeHeaders(this._preserveView),
      signal: this.abortController.signal,
    })
    this.element.dispatchEvent(new CustomEvent('creative-tree:request', {
      bubbles: true,
      detail: { preserveView: this._preserveView, retry: this._retryCount, prefetched: Boolean(initial) },
    }))
    return request
  }

  _fetchTree(viewRestoreGeneration, initial, background) {
    if (viewRestoreGeneration !== this._viewRestoreGeneration) return

    const syncGeneration = this._syncGeneration
    this._treeRequest(initial)
      .then((response) => {
        if (!response.ok) {
          const error = new Error(`Failed to load creatives: ${response.status}`)
          error.status = response.status
          throw error
        }
        return response.json()
      })
      .then(data => this._applyTreeResponse(data, viewRestoreGeneration, { background, syncGeneration }))
      .catch((error) => {
        if (error.name === 'AbortError' || viewRestoreGeneration !== this._viewRestoreGeneration) return
        // Transient network failures (ERR_NETWORK_CHANGED, offline blips, VPN
        // toggles) surface as TypeError "Failed to fetch". Retry briefly so a
        // momentary network event doesn't leave the user with an empty tree.
        if (this._isTransientNetworkError(error) && this._retryCount < TREE_RETRY_DELAYS_MS.length) {
          const delay = TREE_RETRY_DELAYS_MS[this._retryCount]
          this._retryCount += 1
          this._retryTimer = setTimeout(() => this._fetchTree(viewRestoreGeneration, undefined, background), delay)
          return
        }
        console.error(error)
        if (background && ![401, 403, 404].includes(error.status)) return
        this._teardownPagination()
        this.hideLoadingIndicator()
        this.showErrorState()
      })
  }

  _isTransientNetworkError(error) {
    return error instanceof TypeError && /fetch|network/i.test(error.message || '')
  }

  _applyTreeResponse(data, viewRestoreGeneration, { background, syncGeneration }) {
    if (viewRestoreGeneration !== this._viewRestoreGeneration) return
    const nodes = JSON.stringify(data?.creatives)
    if (background) {
      if (nodes === this._renderedNodes) return
      if (syncGeneration !== this._syncGeneration || this._reloadBlocked()) return this.requestReload('reconnect')
      this._prepareRender(true)
    }
    return this._renderTreeResponse(data, viewRestoreGeneration, nodes)
  }

  _renderTreeResponse(data, viewRestoreGeneration, nodes) {
    this.hideLoadingIndicator()
    if (viewRestoreGeneration === 1 && (data?.pagination?.next_cursor || data?.pagination?.branches?.length)) {
      deferOffscreenRows(this.element, this.abortController.signal)
    }
    const syncGeneration = this._syncGeneration
    return this.renderData(data, viewRestoreGeneration).then(() => {
      if (syncGeneration !== this._syncGeneration) return
      if (viewRestoreGeneration === this._viewRestoreGeneration && !data?.pagination?.has_more) {
        this._renderedNodes = nodes
      }
    })
  }

  debouncedLoad({ preserveView = false } = {}) {
    if (this._debouncedLoadTimer) clearTimeout(this._debouncedLoadTimer)
    this._debouncedPreserveView = this._debouncedPreserveView || preserveView
    this._debouncedLoadTimer = setTimeout(() => {
      this._debouncedLoadTimer = null
      // Re-check rather than trusting the check requestReload() already made.
      // Switching rows is a `creative-editing:stop` immediately followed by a
      // `creative-editing:start`, so a refetch drained on the stop is still
      // sitting in this debounce window when the next row opens — and load()
      // replaces the whole container, which would take that row, the editor
      // attached inside it and the unsaved draft out of the document. Re-pend
      // instead of dropping it: the reload is still owed, just not yet safe.
      if (this._reloadBlocked()) {
        this._pendingRefetch = true
        return
      }
      const shouldPreserveView = this._debouncedPreserveView
      this._debouncedPreserveView = false
      if (this._reconnectOnly && this.element.dataset.loadState === 'success') {
        this.load({ preserveView: true, background: true })
      } else {
        this.load({ preserveView: shouldPreserveView })
      }
    }, 300)
  }

  _reloadBlocked() {
    return this._editing || this._reloadHoldCount > 0 || hasPendingCreativeSaves(this.element)
  }

  // A move can finish while another row is being edited. Coalesce retries
  // by destination and fetch fresh children after the last save settles.
  deferBranchReload(row, retry) {
    if (!this._reloadBlocked()) return false
    this._pendingBranches.set(row, retry)
    return true
  }

  // Editing-aware reload — the entry point for anything that wants the tree
  // refetched in response to something that already happened elsewhere (the sync
  // channel, an archive/unarchive that landed, a delete that promoted children to
  // the root). load() replaces the whole container, which takes the row an open
  // editor is attached to out of the document along with the unsaved draft inside
  // it; those callers can land at any moment, including long after the user has
  // moved on to editing a different row. So the reload waits for
  // `creative-editing:stop`, which _handleEditStop drains.
  //
  // Call load() directly only for reloads the user just asked for and is waiting
  // on (filter change, archive toggle), where re-rendering is the point.
  requestReload(reason = 'fallback') {
    // A regular invalidation takes precedence over a coalesced reconnect.
    this._reconnectOnly = this._reconnectOnly !== false && reason === 'reconnect'
    this.element.dispatchEvent(new CustomEvent('creative-tree:reload-requested', {
      bubbles: true, detail: { reason },
    }))
    if (this._reloadBlocked()) {
      this._pendingRefetch = true
      return
    }
    this.debouncedLoad({ preserveView: true })
  }

  // Keep editing-aware reloads pending while an operation is between its local
  // edit flush and its server response. The counter makes overlapping requests
  // release independently without allowing an early reload between them.
  beginReloadHold() {
    this._reloadHoldCount += 1
  }

  endReloadHold() {
    if (this._reloadHoldCount > 0) this._reloadHoldCount -= 1
    this._drainPendingReload()
  }

  // Runs a reload that was deferred, and only that: `creative-sync:release`
  // announces that a save settled, which is not by itself a reason to refetch.
  _drainPendingReload() {
    if (this._reloadBlocked()) return
    const branches = this._pendingBranches
    this._pendingBranches = new Map()
    if (!this._pendingRefetch) {
      branches.forEach((retry, row) => {
        if (this.element.contains(row)) retry(row)
      })
      return
    }
    this._pendingRefetch = false
    this.debouncedLoad({ preserveView: true })
  }
}
