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
