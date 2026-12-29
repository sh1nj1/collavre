import { finishDelete } from './subtree_deletion'
import { alertDialog } from './utils/dialog'
import { invalidateCreativeTree } from './creative_tree_invalidation'
import { restoreTreeEmptyState } from '../modules/creative_tree_empty_state'

export async function applySubtreeResult(result, updateProgress) {
    if (!finishDelete(result)) return
    const { id, ids } = result
    if (!ids.length) {
        invalidateCreativeTree({ failedSubtreeId: String(id) })
        const message = document.getElementById('inline-delete')?.dataset.failureMessage
        if (message) await alertDialog(message)
        return
    }

    const creativeIds = ids.map(String)
    document.dispatchEvent(new CustomEvent('creative-destroyed', {
        detail: { creativeIds, completeIds: true, removesSubtree: true }
    }))
    const removed = new Set(creativeIds)
    document.querySelectorAll('creative-tree-row[creative-id]').forEach(row => {
        const rowId = row.getAttribute('creative-id')
        if (!removed.has(rowId)) return

        document.getElementById(`creative-children-${rowId}`)?.remove()
        const parentId = row.closest('.creative-children')?.id.replace(/^creative-children-/, '')
        row.remove()
        collapseEmptyParent(parentId)
    })
    updateProgress(result.ancestors)
    restoreTreeEmptyState()
}

export function collapseEmptyParent(id) {
    if (!id) return
    const children = document.getElementById(`creative-children-${id}`)
    if (!children || children.querySelector('creative-tree-row')) return
    const parent = document.querySelector(`creative-tree-row[creative-id="${id}"]`)
    if (parent) {
        parent.hasChildren = false
        parent.removeAttribute('has-children')
    }
    children.remove()
}
