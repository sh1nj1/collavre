// Clients without automatic load-more support still receive the full tree.
export function treeHeaders(preserveView = false) {
  const headers = { Accept: 'application/json' }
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

export function createLoadMoreIndicator() {
  const indicator = document.createElement('div')
  indicator.className = 'creative-tree-loading-placeholder creative-chats-load-more'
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
