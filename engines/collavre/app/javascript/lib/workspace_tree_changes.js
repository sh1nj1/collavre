// The same origin can appear under several links. Only project display fields,
// never placement, permissions or HTML from another occurrence.
function visit(nodes, callback) {
  for (const node of nodes || []) {
    callback(node)
    visit(node.children, callback)
  }
}

function patch(node, content) {
  if (!node || !content || node.content_version >= content.content_version) return false
  const changed = node.label !== content.label || node.snippet !== content.snippet
  node.label = content.label
  node.snippet = content.snippet
  node.content_version = content.content_version
  return changed
}

function matches(node, id) {
  return Boolean(node) && String(node.content_id ?? node.id) === id
}

function updateRow(item, content) {
  const row = item.firstElementChild
  const link = row.querySelector('a')
  link.textContent = link.dataset.originalLabel = content.label
  link.dataset.creativeSnippet = content.snippet || content.label
  row.querySelector('button')?.setAttribute('aria-label', content.label)
}

export function applyWorkspaceContent(controller, content) {
  if (!content?.content_id || !content.content_version || typeof content.label !== 'string') return false
  const id = String(content.content_id)
  for (const pending of [controller.pendingContent, controller.hoverContent]) {
    if (pending && !(pending.get(id)?.content_version >= content.content_version)) pending.set(id, content)
  }

  // A drag hover replaces nodesData but redraws only the hovered branch, so
  // each row is compared with the node it was last drawn from.
  controller.treeTarget.querySelectorAll('.creative-workspace-tree-item').forEach(item => {
    const node = controller.renderedNodes.get(item)
    if (matches(node, id) && patch(node, content)) updateRow(item, content)
  })
  visit(controller.nodesData, node => {
    if (matches(node, id)) patch(node, content)
  })
  return true
}

export function replayWorkspaceContent(nodes, pending) {
  if (pending?.size) visit(nodes, node => patch(node, pending.get(String(node.content_id ?? node.id))))
}

// A null scope requires an authoritative tree (roots, unknown parents,
// ambiguous links, permission changes and overlapping structural requests).
function affectedParents(controller, event) {
  const parents = eventParents(controller, event)
  if (!parents || parents.size > 5 || parents.has(null)) return null
  for (const id of parents) {
    if (!uniqueParent(controller, id)) return null
  }
  return parents
}

function uniqueParent(controller, id) {
  const node = controller.findNode(controller.nodesData || [], id)
  if (!node || String(node.content_id ?? node.id) !== id) return false
  let count = 0
  visit(controller.nodesData, candidate => {
    if (String(candidate.content_id ?? candidate.id) === id) count++
  })
  return count === 1
}

function eventParents(controller, event) {
  const detail = event?.detail || {}
  const target = detail.targetCreativeId
  const deleting = event?.type === 'creative-destroyed'
  const ids = deleting ? detail.creativeIds : detail.movedIds || detail.creativeIds
  if (detail.createdUnder) return new Set([String(detail.createdUnder)])
  // Without the server's full list, links to a deleted origin may sit under
  // parents this event does not name, so only a full read can drop them.
  if (!ids?.length || !(deleting ? detail.completeIds : target)) return null
  return placementParents(controller, ids, target, detail.direction)
}

function placementParents(controller, ids, target, direction) {
  const parents = new Set(ids.map(id => parentOf(controller, id)))
  if (target) parents.add(direction === 'child' ? String(target) : parentOf(controller, target))
  return parents
}

function parentOf(controller, id) {
  return controller.findWorkspaceItem(id)?.parentElement.closest('li[data-creative-id]')?.dataset.creativeId || null
}

async function fetchWorkspaceBranches(controller, parents, options) {
  const branches = new Map()
  await Promise.all([...parents].map(async id => {
    const url = new URL(controller.workspaceTreeUrl(), window.location.origin)
    url.searchParams.set('id', id)
    const response = await fetch(url.pathname + url.search, options)
    if (!response.ok) throw new Error('Workspace branch unavailable')
    const data = await response.json()
    if (String(data.workspace_parent_id) !== id || !Array.isArray(data.creatives)) throw new Error('Unknown workspace parent')
    branches.set(id, data.creatives)
  }))
  const merge = nodes => nodes.map(node => {
    const id = String(node.id)
    const children = branches.get(id)
    if (!children) return { ...node, children: merge(node.children || []) }
    return { ...node, has_children: children.length > 0, children: controller.expandedCreativeIds.has(id) ? children : [] }
  })
  // Rows outside these branches are reused, so only fetched rows prove access.
  return { creatives: merge(controller.nodesData), confirmed: [...branches.values()].flat() }
}

export async function fetchWorkspaceTree(controller, expandedIds, options, parents) {
  if (parents && !controller.pendingRevealPath) {
    try {
      return await fetchWorkspaceBranches(controller, parents, options)
    } catch (error) {
      if (options.signal.aborted) throw error
      // An unavailable parent can mean a move or loss of access.
    }
  }
  const response = await fetch(controller.workspaceTreeUrl(expandedIds), options)
  if (!response.ok) throw new Error(`Failed to load workspace tree: ${response.status}`)
  return response.json()
}

export function scheduleWorkspaceRefresh(controller, event) {
  const scope = controller.pendingContent ? null : affectedParents(controller, event)
  controller.refreshParents = controller.refreshTimeout ? mergeParents(controller.refreshParents, scope) : scope
  controller.revealDropDestination(event)
  if (controller.refreshTimeout) window.clearTimeout(controller.refreshTimeout)
  controller.refreshTimeout = window.setTimeout(() => {
    controller.refreshTimeout = null
    controller.load({ showLoading: false, syncChat: false, preserveView: true, reconcile: true, parents: controller.refreshParents })
  }, 100)
}

function mergeParents(previous, next) {
  if (!previous || !next) return null
  const ids = new Set([...previous, ...next])
  return ids.size <= 5 ? ids : null
}

export function announceWorkspaceChange(action, creative, attachmentCreated) {
  const detail = { attachmentCreated }
  if (action === 'updated') detail.content = creative.workspace_content
  if (action === 'created' && creative.parent_id) detail.createdUnder = creative.parent_id
  // handleDestroyed already announced the affected placements.
  if (action === 'destroyed') detail.alreadyDestroyed = true
  document.dispatchEvent(new CustomEvent('workspace-tree:invalidate', { detail }))
}
