import { branchShownElsewhere, refreshMovedRowsProgress } from './row_progress'
import { creativeStore } from './creative_store'
import { creativeTreeController } from './tree_controller_lookup'
import { reloadBranch } from './drag_drop/reload_branch'
import { listIsSettled } from './tree_reload_events'

// Only the immediate sibling order needs reconciliation for a normal insert.
// Verify the placement against the last server response before reusing its URL.
export function refreshCreatedBranch(tree, container, creative) {
  const parentId = creative.parent_id
  const ancestors = Array.isArray(creative.ancestors) ? creative.ancestors : []
  if (!parentId || tree === container || tree.dataset.partialTree || !listIsSettled(tree)) return false
  const row = container.previousElementSibling
  if (!matchesParent(row, container, parentId) || !tree.contains(row) || !creativeTreeController()) return false
  if (tree.querySelectorAll(`#creative-children-${parentId}`).length !== 1 || branchShownElsewhere(parentId)) return false
  reloadBranch(row)
  // The broadcast captured percentages before its job was enqueued. Jobs
  // can arrive in reverse order, so re-read the visible roll-ups as well.
  refreshMovedRowsProgress({ fromParentIds: [parentId], ancestorIds: ancestors.map(entry => entry.id) })
  return true
}

function matchesParent(row, container, parentId) {
  const parent = creativeStore.get(row)
  return parent?.branch?.url && String(parent.id) === String(parentId) &&
    parent.branch.url === container.dataset.loadUrl && parent.branch.id === container.id &&
    container.dataset.loaded === 'true' && !row.hasAttribute('data-linked-id') &&
    (!row.dataset.originId || row.dataset.originId === String(parentId))
}
