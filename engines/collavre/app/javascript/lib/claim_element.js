// @ts-check
// turbo:load fires for workspace frame visits too, which keep the elements
// outside the frame, and a page restored from the Turbo cache is a clone that
// kept its attributes but not its listeners. So remember which elements were
// set up by identity, not by a marker on them.

/** @returns {(element: Element) => boolean} true the first time an element is passed */
export function createClaim() {
  const claimed = new WeakSet()
  return (element) => {
    if (claimed.has(element)) return false
    claimed.add(element)
    return true
  }
}
