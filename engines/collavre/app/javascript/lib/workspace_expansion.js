// @ts-check
export const MAX_EXPANDED_BRANCHES = 100

/**
 * Prefer evicting older unrelated branches. A protected path is root-first,
 * so trim it from the leaf to keep the remaining prefix reachable.
 * @param {Set<string>} expanded
 * @param {Set<string>} pendingDestinations
 * @param {Array<string | number>} path
 */
export function trimExpandedBranches(expanded, pendingDestinations, path) {
  if (expanded.size <= MAX_EXPANDED_BRANCHES) return

  const orderedPath = path.map(String)
  const protectedIds = new Set(orderedPath)
  const unrelated = [...expanded].filter(id => !protectedIds.has(id))
  for (const id of [...unrelated, ...orderedPath.reverse()]) {
    if (expanded.size <= MAX_EXPANDED_BRANCHES) break
    if (expanded.delete(id)) pendingDestinations.delete(id)
  }
}
