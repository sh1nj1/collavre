import csrfFetch from './api/csrf_fetch'
import { finishDelete, pendingDeletes } from './subtree_deletion'
import { alertDialog } from './utils/dialog'
import { invalidateCreativeTree } from './creative_tree_invalidation'
import { restoreTreeEmptyState } from '../modules/creative_tree_empty_state'

const RECONCILE_ATTEMPTS = 3
const RECONCILE_RETRY_MS = 2000

// The result stream is sent once. After a (re)connection, ask the server about
// each delete still pending; one that has not finished yet stays pending and is
// reported on the stream, which is connected by now.
export function reconcileDeletes(apply) {
    return Promise.all(pendingDeletes().map(([id, job]) => reconcileDelete(id, job, apply)))
}

async function reconcileDelete(id, job, apply) {
    const isPending = () => pendingDeletes().some(([key, value]) => key === id && value === job)
    for (let attempt = 1; isPending(); attempt += 1) {
        try {
            const result = await fetchOutcome(job)
            if (!result || !isPending()) return
            await apply(result)
            // The list may already show a read newer than this outcome.
            if (result.ids.length) {
                document.dispatchEvent(new CustomEvent('creative-sync:refetch', { detail: { reconnect: true } }))
            }
            return
        } catch {
            if (attempt === RECONCILE_ATTEMPTS) return
            await new Promise(resolve => setTimeout(resolve, RECONCILE_RETRY_MS))
        }
    }
}

async function fetchOutcome(job) {
    const response = await csrfFetch(`/creatives/subtree_deletions/${encodeURIComponent(job)}`, {
        headers: { Accept: 'application/json' },
    })
    if (!response.ok) throw new Error(`Subtree outcome request failed: ${response.status}`)
    return response.status === 204 ? null : response.json()
}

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
