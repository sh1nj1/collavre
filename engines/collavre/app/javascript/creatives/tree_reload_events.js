// Changes drawn on the rows in place. A tree read already under way may predate
// them, and the last rendered response no longer describes the list.
export const ROW_MUTATIONS = [
  'collavre:creative-synced', 'creative-tree:progress-saved', 'creative-sync:release',
  'creative-destroyed', 'creative-subtree:completed',
]

// What makes the creative list refetch itself, and what only lets a refetch it
// already owes go ahead. Returns the function that stops listening.
//
//   creative-sync:refetch            something changed that the list cannot
//                                    render from what it has
//   creative-sync:release            a save settled; the row already shows it,
//                                    so only a reload held back by it is due
//   collavre:creative-drop-complete  a drop landed; the list refetches unless it
//                                    rendered the drop in place (`rendered`),
//                                    which every move does that the rows and
//                                    branches on screen can show. A link drop,
//                                    a branch drawn twice and rows that were
//                                    never drawn joining the top of the list
//                                    leave it behind
//
// A filtered list is the exception to both shortcuts: which rows it holds and
// the progress each shows come from the filter, so only a refetch can say what
// a save or a drop did to it.
const FILTER_PARAMS = [
  'tags', 'min_progress', 'max_progress', 'search', 'has_comments', 'has_cron', 'reaction_emoji',
  'due_before', 'due_after', 'has_due_date', 'assignee_id', 'unassigned', 'comment',
]

// Mirrors Creatives::FilterState#active? for the URL the list loads from.
export function listIsFiltered() {
  const url = document.querySelector('[data-creatives--tree-url-value]')?.getAttribute('data-creatives--tree-url-value')
  const params = new URL(url || '', window.location.origin).searchParams
  return FILTER_PARAMS.some((name) => [name, `${name}[]`].some((key) => params.getAll(key).some(Boolean)))
}

// Whether a row can join the list without asking the server: a filtered list
// needs the server to decide membership, and a list that is still loading may
// be redrawn from an answer older than the row.
export function listIsSettled(treeContainer) {
  return treeContainer.dataset.loaded === 'true' && !listIsFiltered()
}

export function listenForTreeReloads({ reload, release, hasCursor, invalidateCursor }) {
  const handleSettled = () => (listIsFiltered() ? reload('filtered-save') : release())
  const handleDrop = (event) => {
    // Reordering can resequence even unseen siblings. Stop pending page
    // requests immediately, before the debounced reload captures view state.
    if (hasCursor?.()) {
      invalidateCursor()
      reload('cursor-drop')
    } else if (listIsFiltered() || !event?.detail?.rendered) reload('drop')
  }
  const handleRefetch = event => {
    if (event.detail?.reconnect) return reload('reconnect')
    reload(event.detail?.created ? 'create' : 'sync')
  }
  document.addEventListener('creative-sync:refetch', handleRefetch)
  document.addEventListener('creative-sync:release', handleSettled)
  window.addEventListener('collavre:creative-drop-complete', handleDrop)
  return () => {
    document.removeEventListener('creative-sync:refetch', handleRefetch)
    document.removeEventListener('creative-sync:release', handleSettled)
    window.removeEventListener('collavre:creative-drop-complete', handleDrop)
  }
}

export function reconcileCreatedRow(treeContainer) {
  // An insert can resequence existing siblings without broadcasting their
  // new positions. Job delivery can also differ from commit order.
  const treeUrl = treeContainer.getAttribute('data-creatives--tree-url-value')
  const params = new URL(treeUrl || '', window.location.origin).searchParams
  // Chats are ordered by comment recency. Reloading would discard their loaded pages.
  const isChatsFeed = params.get('comment') === 'true' && params.get('search_mode') !== 'tree'
  if (!isChatsFeed) document.dispatchEvent(new CustomEvent('creative-sync:refetch', { detail: { created: true } }))
}
