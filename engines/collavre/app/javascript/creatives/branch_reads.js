// A branch can be read by more than one caller at a time: a click that opens
// it, a hover during a drag, a move that landed in it. Only the read that
// started last may draw the branch, or an answer from before a move would put
// back what the branch held then.
const reads = new WeakMap()

// Runs `start(isLatest)` as the newest read of the branch and returns its promise.
export function readBranch(container, start) {
  const read = {}
  reads.set(container, read)
  read.done = Promise.resolve(start(() => reads.get(container) === read))
  return read.done
}

// Settles once the newest read of the branch has, with whether it holds rows.
export function latestBranchRead(container) {
  return Promise.resolve(reads.get(container)?.done)
    .catch(() => {})
    .then(() => !!container.querySelector('creative-tree-row'))
}
