// A branch can be read by more than one caller at a time: a click that opens
// it, a hover during a drag, a move that landed in it. Only the read that
// started last may draw the branch, or an answer from before a move would put
// back what the branch held then.
const reads = new WeakMap()

export function invalidateBranchRead(container) {
  const read = reads.get(container)
  if (read) read.stale = true
}

// Runs `start(isLatest)` as the newest read of the branch and returns its promise.
export function readBranch(container, start) {
  const read = {}
  reads.set(container, read)
  // Coalesce notifications until the response arrives. Both expansion paths
  // wait for the newest read when their response has been superseded.
  const isLatest = () => {
    if (reads.get(container) !== read) return false
    if (!read.stale) return true
    readBranch(container, start)
    return false
  }
  read.done = Promise.resolve(start(isLatest))
  return read.done
}

// Settles once the newest read of the branch has, with whether it holds rows.
export function latestBranchRead(container) {
  return Promise.resolve(reads.get(container)?.done)
    .catch(() => {})
    .then(() => !!container.querySelector('creative-tree-row'))
}
