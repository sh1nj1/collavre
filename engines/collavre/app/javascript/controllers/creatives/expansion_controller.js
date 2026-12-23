import { Controller } from '@hotwired/stimulus'
import { reserveExpansionIntent } from '../../lib/api/expansion_intent'
import { queueExpansionSave } from '../../lib/api/expansion_save_queue'
import { appendCreativeNodes, renderCreativeTree, dispatchCreativeTreeUpdated } from '../../creatives/tree_renderer'
import { latestBranchRead, readBranch } from '../../creatives/branch_reads'

export default class extends Controller {
  static targets = ['expand']

  connect() {
    this.rowIntents = new WeakMap()
    this.manualExpansions = new WeakMap()
    this.userId = document.body.dataset.currentUserId
    this.saveQueue = Promise.resolve()
    this.allExpanded = false
    this.currentCreativeId = null
    this.handleToggleEvent = this.handleToggleEvent.bind(this)
    this.handleTreeUpdated = this.handleTreeUpdated.bind(this)
    this.element.addEventListener('creative-toggle-click', this.handleToggleEvent)
    this.element.addEventListener('creative-tree:updated', this.handleTreeUpdated)
    this.setup()
  }

  disconnect() {
    this.rowIntents = new WeakMap()
    this.manualExpansions = new WeakMap()
    this.element.removeEventListener('creative-toggle-click', this.handleToggleEvent)
    this.element.removeEventListener('creative-tree:updated', this.handleTreeUpdated)
  }

  toggleAll(event) {
    event.preventDefault()
    this.allExpanded = !this.allExpanded
    const rows = this.element.querySelectorAll('creative-tree-row')
    rows.forEach((row) => {
      if (this.allExpanded) {
        this.expandRow(row)
      } else {
        this.collapseRow(row)
      }
    })
    this.updateExpandButton()
  }

  handleToggleEvent(event) {
    const row = event.detail?.component
    if (!row) return
    this.toggleRow(row)
  }

  handleTreeUpdated(event) {
    const container =
      event?.target && typeof event.target.querySelectorAll === 'function'
        ? event.target
        : this.element
    this.initializeRows(container || this.element)
  }

  setup() {
    this.currentCreativeId = this.computeCurrentCreativeId()
    this.allExpanded = false
    this.updateExpandButton()
    this.initializeRows(this.element)
  }

  computeCurrentCreativeId() {
    // Try URL path first: /creatives/:id
    const match = window.location.pathname.match(/\/creatives\/(\d+)/)
    let id = match ? match[1] : null

    // Try URL params: ?id=...
    if (!id) {
      const params = new URLSearchParams(window.location.search)
      id = params.get('id')
    }

    // Fallback: get ID from title row element
    if (!id) {
      const titleRow = this.element.querySelector('creative-tree-row[is-title]')
      id = titleRow?.getAttribute('creative-id')
    }

    return id
  }

  updateExpandButton() {
    if (!this.hasExpandTarget) return
    const button = this.expandTarget
    const expandIcon = button.querySelector('.icon-expand')
    const collapseIcon = button.querySelector('.icon-collapse')
    if (expandIcon) expandIcon.style.display = this.allExpanded ? 'none' : ''
    if (collapseIcon) collapseIcon.style.display = this.allExpanded ? '' : 'none'
    const expandText = button.dataset.expandText
    const collapseText = button.dataset.collapseText
    button.ariaLabel = this.allExpanded ? collapseText : expandText
  }

  toggleRow(row) {
    if (row.expanded) {
      this.collapseRow(row, { persist: true })
    } else {
      this.expandRow(row, { persist: true })
    }
  }

  expandRow(row, { persist = false } = {}) {
    const intent = {}
    if (persist) {
      intent.order = reserveExpansionIntent(this.userId)
      this.manualExpansions.set(row, intent)
    }
    this.rowIntents.set(row, intent)
    const creativeId = this.rowCreativeId(row)
    const childrenDiv = this.childrenContainerFor(row)
    return this.ensureLoaded(row, childrenDiv).then((hasChildren) => {
      this.finishManualExpansion(row, intent, creativeId, hasChildren && !!childrenDiv)
      if (this.rowIntents.get(row) !== intent) return
      // Nothing is known about a branch that failed to load: leave it to retry.
      if (hasChildren === null) return this.collapseRow(row)
      if (!hasChildren || !childrenDiv) {
        row.hasChildren = false
        this.collapseRow(row)
        return
      }
      childrenDiv.style.display = ''
      childrenDiv.dataset.expanded = 'true'
      row.expanded = true
    })
  }

  // Bulk toggles supersede the display, but only a manual toggle cancels a save.
  finishManualExpansion(row, intent, creativeId, loaded) {
    if (this.manualExpansions.get(row) !== intent) return
    this.manualExpansions.delete(row)
    if (loaded) this.saveExpansionState(creativeId, true, intent.order)
  }

  collapseRow(row, { persist = false } = {}) {
    this.rowIntents.delete(row)
    if (persist) this.manualExpansions.delete(row)
    const creativeId = this.rowCreativeId(row)
    const childrenDiv = this.childrenContainerFor(row)
    if (childrenDiv) {
      childrenDiv.style.display = 'none'
      childrenDiv.dataset.expanded = 'false'
    }
    row.expanded = false
    if (persist) this.saveExpansionState(creativeId, false)
  }

  // Resolves to whether the branch has children, or null when it failed to load.
  ensureLoaded(row, childrenDiv) {
    if (!childrenDiv) {
      row.hasChildren = false
      row.loadingChildren = false
      return Promise.resolve(false)
    }

    if (childrenDiv.dataset.loaded === 'true') {
      const has = childrenDiv.dataset.pendingChildren === 'true' || !!childrenDiv.querySelector('creative-tree-row')
      row.hasChildren = has
      row.loadingChildren = false
      return Promise.resolve(has)
    }

    const url = childrenDiv.dataset.loadUrl
    if (!url) {
      row.hasChildren = false
      row.loadingChildren = false
      return Promise.resolve(false)
    }

    row.loadingChildren = true

    // A read that started later (a move that landed in the branch) draws it;
    // this answer may be from before that move.
    const superseded = () => latestBranchRead(childrenDiv).then((has) => {
      if (!has && childrenDiv.dataset.loaded !== 'true') return null
      row.hasChildren = has
      return has
    })

    return readBranch(childrenDiv, (isLatest) => fetch(url, { headers: { Accept: 'application/json', 'X-Tree-Page': '1' } })
      .then((response) => {
        if (!response.ok) throw new Error(`Failed to load children: ${response.status}`)
        return response.json()
      })
      .then((data) => {
        if (!isLatest()) return superseded()
        const nodes = Array.isArray(data?.creatives) ? data.creatives : []
        renderCreativeTree(childrenDiv, nodes)
        this.addNextPage(childrenDiv, data, isLatest)
        childrenDiv.dataset.loaded = 'true'
        dispatchCreativeTreeUpdated(childrenDiv)
        const has = !!childrenDiv.querySelector('creative-tree-row')
        row.hasChildren = has
        return has
      })
      .catch((error) => {
        console.error(error)
        if (!isLatest()) return superseded()
        return null
      })
      .finally(() => {
        row.loadingChildren = false
      }))
  }

  addNextPage(container, data, isLatest) {
    if (!data?.next_cursor) return

    const button = document.createElement('button')
    button.type = 'button'
    button.textContent = data.more_label
    button.addEventListener('click', async () => {
      button.disabled = true
      try {
        const url = new URL(container.dataset.loadUrl, window.location.href)
        url.searchParams.set('cursor', data.next_cursor)
        const response = await fetch(url.href, { headers: { Accept: 'application/json' } })
        if (!response.ok) throw new Error(`Failed to load children: ${response.status}`)
        const page = await response.json()
        if (!container.contains(button) || !isLatest()) return

        button.remove()
        appendCreativeNodes(container, page.creatives)
        this.addNextPage(container, page, isLatest)
        dispatchCreativeTreeUpdated(container)
      } catch (error) {
        console.error(error)
      } finally {
        button.disabled = false
      }
    })
    container.appendChild(button)
  }

  initializeRows(container) {
    container.querySelectorAll('creative-tree-row').forEach((row) => {
      this.syncInitialState(row)
    })
  }

  syncInitialState(row) {
    const childrenDiv = this.childrenContainerFor(row)

    // If the row claims it has children but no children container exists,
    // correct the hasChildren flag so the chevron is hidden.
    if (row.hasChildren && !childrenDiv) {
      row.hasChildren = false
    }

    const shouldExpand =
      this.allExpanded ||
      row.expanded ||
      (childrenDiv && childrenDiv.dataset.expanded === 'true')

    if (shouldExpand && row.hasChildren) {
      this.expandRow(row)
    } else {
      this.collapseRow(row)
    }
  }

  childrenContainerFor(row) {
    const creativeId = this.rowCreativeId(row)
    if (!creativeId) return null
    return document.getElementById(`creative-children-${creativeId}`)
  }

  rowCreativeId(row) {
    return row.creativeId || row.getAttribute('creative-id')
  }

  saveExpansionState(creativeId, expanded, intent) {
    if (!creativeId) return
    if (this.currentCreativeId === null || this.currentCreativeId === undefined) {
      this.currentCreativeId = this.computeCurrentCreativeId()
    }
    const contextId = this.currentCreativeId ?? null

    this.saveQueue = queueExpansionSave(this.userId, {
      creative_id: contextId,
      node_id: creativeId,
      expanded,
    }, intent)
  }
}
