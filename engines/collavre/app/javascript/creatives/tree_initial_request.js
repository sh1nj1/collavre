import { fetchTree } from './tree_snapshot'
import { treeHeaders } from './tree_pagination'

export function startTreeRequest(url) {
  const controller = new AbortController()
  const response = fetchTree(url, { headers: treeHeaders(), signal: controller.signal })
  // The tree controller may not exist yet. Its normal retry path handles
  // rejection once it takes ownership of the original promise.
  response.catch(() => {})
  return { url, controller, response }
}

// Only actual, unfiltered workspace visits can predict the JSON endpoint.
// The HTML response remains authoritative for both the URL and the view.
export function startWorkspaceTreeRequest(event) {
  const frame = event.target
  const { url, fetchOptions } = event.detail || {}
  frame.treeRequest?.controller.abort()
  delete frame.treeRequest
  if (!url || fetchOptions?.method?.toUpperCase() !== 'GET') return

  const treeUrl = workspaceTreeUrl(url)
  if (!treeUrl) return

  const request = startTreeRequest(treeUrl)
  frame.treeRequest = request
  const { signal } = request.controller
  fetchOptions.signal?.addEventListener('abort', () => request.controller.abort(), { once: true, signal })
  frame.addEventListener('turbo:before-frame-render', ({ detail }) => {
    delete frame.treeRequest
    const tree = detail.newFrame.querySelector('#creatives')
    if (tree) tree.treeRequest = request
    else request.controller.abort()
  }, { once: true, signal })
}

function workspaceTreeUrl(url) {
  const target = new URL(url, window.location.origin)
  if (target.origin !== window.location.origin || target.pathname.startsWith('//')) return
  const match = target.pathname.match(/^(.*\/creatives)(?:\/(\d+))?$/)
  if (!match) return
  const id = match[2] || target.searchParams.get('id')
  if (!/^\d+$/.test(id) || target.searchParams.size !== (match[2] ? 0 : 1)) return

  return `${match[1]}?format=json&id=${id}`
}

export function takeTreeRequest(element, url, preserveView) {
  const script = document.head.querySelector('script[data-initial-tree-url]')
  const request = element.treeRequest || script?.treeRequest
  delete element.treeRequest
  script?.remove()
  if (!request) return
  if (request.url === url && !preserveView && !request.controller.signal.aborted) return request

  request.controller.abort()
}
