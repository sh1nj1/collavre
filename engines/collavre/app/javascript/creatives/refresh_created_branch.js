import { creativeStore } from './creative_store'
import { creativeTreeController } from './tree_controller_lookup'
import { reloadBranch } from './drag_drop/reload_branch'
import { listIsSettled } from './tree_reload_events'

// Only the immediate sibling order needs reconciliation for a normal insert.
// Verify the placement against the last server response before reusing its URL.
export function refreshCreatedBranch(tree, container, parentId) {
  if (!parentId || tree === container || tree.dataset.partialTree || !listIsSettled(tree)) return false
  const row = container.previousElementSibling
  if (!matchesParent(row, container, parentId) || !tree.contains(row) || !creativeTreeController()) return false
  if (tree.querySelectorAll(`#creative-children-${parentId}`).length !== 1 ||
      tree.querySelector(`creative-tree-row[data-origin-id="${parentId}"]:not([creative-id="${parentId}"])`)) return false
  reloadBranch(row)
  return true
}

function matchesParent(row, container, parentId) {
  const parent = creativeStore.get(row)
  return parent?.branch?.url && String(parent.id) === String(parentId) &&
    parent.branch.url === container.dataset.loadUrl && parent.branch.id === container.id &&
    container.dataset.loaded === 'true' && !row.hasAttribute('data-linked-id') &&
    (!row.dataset.originId || row.dataset.originId === String(parentId))
}
