// Compute the correct relative level for a creative based on its parent's DOM level.
// The broadcast sends absolute level (ancestors.size + 1), but the tree view uses
// relative levels starting at 1. Without this adjustment, broadcasts after drag & drop
// on sub-pages would overwrite the relative level with the absolute level, causing
// creatives to appear 1-3 levels deeper than expected.
export function computeRelativeLevel(creative) {
    const parentId = creative.parent_id
    if (!parentId) return 1 // root-level creative

    const parentRow = document.querySelector(`creative-tree-row[creative-id="${parentId}"]`)
    if (!parentRow) return null // parent not in DOM — cannot compute

    // Title row's children start at level 1 (same as title), not level + 1
    if (parentRow.hasAttribute('is-title')) return 1

    const parentLevel = Number(parentRow.getAttribute('level') || parentRow.level || 1)
    return parentLevel + 1
}
