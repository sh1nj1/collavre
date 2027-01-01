// Clients without automatic load-more support still receive the full tree.
export function treeHeaders(preserveView = false) {
  // Request a 401 instead of following a login redirect when the session expires.
  const headers = { Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' }
  if (!preserveView && typeof IntersectionObserver !== 'undefined') headers['X-Tree-Page'] = '1'
  return headers
}

export function nextTreeUrl(currentUrl, pagination) {
  const url = new URL(currentUrl, window.location.origin)
  if (pagination?.next_cursor) url.searchParams.set('cursor', pagination.next_cursor)
  else if (pagination?.next_page) url.searchParams.set('page', String(pagination.next_page))
  else return null
  return url.pathname + url.search
}

// A single sentinel drains the unfinished path from the deepest list out.
// Keep the direct cursor until all of its preceding descendants are present.
function branchTarget(tree, branch) {
  // Linked origins may repeat a descendant. Only the last occurrence
  // on the rendered path can be interrupted by the page boundary.
  const matches = tree.querySelectorAll(`#creative-children-${branch.id}`)
  return matches[matches.length - 1]
}

export function nextTreeRequest(tree, currentUrl, pagination) {
  const branch = pagination?.branches?.[0]
  if (!branch) return { target: tree, url: nextTreeUrl(currentUrl, pagination) }

  const target = branchTarget(tree, branch)
  if (!target?.dataset.loadUrl) return {}
  const url = new URL(target.dataset.loadUrl, window.location.origin)
  url.searchParams.set('tree_root_id', new URL(currentUrl, window.location.origin).searchParams.get('id') || '')
  return { target, url: branch.next_cursor ? nextTreeUrl(url, branch) : url.pathname + url.search }
}

export function advanceTreePage(pagination, data) {
  const branch = pagination?.branches?.[0]
  if (!branch) return data?.pagination || null

  if (data.next_cursor) branch.next_cursor = data.next_cursor
  else pagination.branches.shift()
  // Finish newly interrupted descendants before resuming this list.
  if (data.branches?.length) pagination.branches.unshift(...data.branches)
  return pagination.branches.length || pagination.next_cursor ? pagination : null
}

export function createTreeLoadingIndicator() {
  const indicator = document.createElement('div')
  indicator.className = 'creative-tree-loading-placeholder'
  indicator.setAttribute('role', 'status')
  indicator.setAttribute('aria-live', 'polite')
  indicator.innerHTML = `
    <span class="creative-loading-indicator" aria-hidden="true">
      <span class="creative-loading-dot">.</span>
      <span class="creative-loading-dot">.</span>
      <span class="creative-loading-dot">.</span>
    </span>
  `
  return indicator
}

export function createLoadMoreIndicator() {
  const indicator = createTreeLoadingIndicator()
  indicator.classList.add('creative-chats-load-more')
  return indicator
}

export function markPendingBranch(tree, pagination) {
  const branch = pagination?.branches?.[0]
  if (branch && !branch.next_cursor) branchTarget(tree, branch)?.setAttribute('data-pending-children', 'true')
}

// Turbo clones the sentinel but not its observer. Removing the sentinel
// during a mutation also invalidates the saved cursor.
export function takeTreePagination(tree) {
  const sentinel = tree.querySelector(':scope > .creative-chats-load-sentinel')
  sentinel?.remove()
  tree.querySelector(':scope > .creative-chats-load-more')?.remove()
  if (!sentinel || typeof IntersectionObserver === 'undefined') return null
  try {
    const pagination = JSON.parse(sentinel.dataset.treePagination)
    return pagination?.has_more && (pagination.next_cursor || pagination.branches?.length) ? pagination : null
  } catch {
    return null
  }
}

export function syncTreeSentinel(tree, pagination, loadMore, { sentinel, observer }) {
  // Re-observe even when a short page leaves the sentinel in view.
  observer?.disconnect()
  if (sentinel?.parentNode !== tree) {
    sentinel = document.createElement('div')
    sentinel.className = 'creative-chats-load-sentinel'
    sentinel.setAttribute('aria-hidden', 'true')
    observer = new IntersectionObserver((entries) => {
      if (entries.some((entry) => entry.isIntersecting)) loadMore()
    }, { root: null, rootMargin: '300px' })
  }
  sentinel.dataset.treePagination = JSON.stringify(pagination)
  tree.appendChild(sentinel)
  observer.observe(sentinel)
  return { sentinel, observer }
}
