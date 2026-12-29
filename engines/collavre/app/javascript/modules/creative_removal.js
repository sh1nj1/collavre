// Link shells display origin descendants, which must survive shell removal.
export function updateRemovalButtons(button, recursiveButton, isLink) {
  if (button) {
    const label = isLink ? button.dataset.removeLinkLabel : button.dataset.deleteLabel;
    if (label) button.textContent = button.title = label;
    const confirmation = isLink ? button.dataset.removeLinkConfirm : button.dataset.deleteConfirm;
    if (confirmation) button.dataset.confirm = confirmation;
  }
  if (recursiveButton) recursiveButton.hidden = isLink;
}

export function promotesChildrenToRoot({ isLink, withChildren, parentTree, hasChildren, childrenTree }) {
  return !isLink && !withChildren && !parentTree &&
    (hasChildren || !!childrenTree?.querySelector('creative-tree-row'));
}

// True when nothing survives the removal under the removed creative: a link shell
// (its displayed children belong to the origin and go with it from this view),
// a recursive delete, or a creative with no children to promote.
export function removalRemovesSubtree({ isLink, withChildren, hasChildren, childrenTree }) {
  return isLink || withChildren ||
    !(hasChildren || !!childrenTree?.querySelector('creative-tree-row'));
}

export function serverDestroyedIds(response) {
  return (response?.headers?.get('X-Destroyed-Creative-Ids') || '').split(',').filter(Boolean);
}

// The server lists what it actually removed (links to a deleted origin included).
// Displayed rows are never added: a link shell shows its origin's children, which
// survive the delete. Without the list only the clicked creative is announced and
// the sidebar falls back to a refetch.
export function destroyedEventDetail(response, id, removal) {
  if (response?.status === 202 && removal.withChildren) {
    return { creativeIds: [String(id)], removesSubtree: true, pending: true };
  }
  const serverIds = serverDestroyedIds(response);
  return {
    creativeIds: serverIds.length > 0 ? serverIds : [String(id)],
    completeIds: serverIds.length > 0,
    removesSubtree: serverIds.length > 0 && removalRemovesSubtree(removal),
  };
}

// One announcement for several deletes. It is complete only when every response
// listed its removals; otherwise a link elsewhere in the sidebar may be missing.
export function batchDestroyedEventDetail(ids, responses) {
  const serverIds = responses.map(serverDestroyedIds);
  return {
    creativeIds: [...new Set(serverIds.flatMap((listed, index) => [String(ids[index]), ...listed]))],
    completeIds: serverIds.every((listed) => listed.length > 0),
  };
}

export function shouldRefreshRemovalParent(isLink, withChildren, childrenTree, parentTree) {
  return !isLink && !withChildren && childrenTree && parentTree;
}
