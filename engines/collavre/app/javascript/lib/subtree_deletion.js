// The stream and HTTP response can arrive in either order. Other tabs see
// only the stream, so retain a bounded history keyed by the individual job.
const outcomes = new Map()
const pending = new Map()

export function acknowledgeDelete(id, job) {
  const result = outcomes.get(job)
  if (result) return result
  if (job) pending.set(String(id), job)
  return null
}

export function finishDelete(result) {
  const { id, job_id: job } = result
  // Reconnecting can deliver one outcome twice: by stream and by request.
  if (job && outcomes.get(job)?.ids.length === result.ids.length) return false
  if (job) {
    outcomes.set(job, result)
    if (outcomes.size > 100) outcomes.delete(outcomes.keys().next().value)
  }
  const key = String(id)
  if (pending.has(key) && pending.get(key) !== job && !result.ids.length) return false
  pending.delete(key)
  const tree = document.getElementById('creatives')
  if (tree?.dataset.pendingSubtreeId === key) delete tree.dataset.pendingSubtreeId
  return true
}

// [creative id, job id] of every delete whose outcome this page still waits for.
export function pendingDeletes() {
  const { pendingSubtreeId: id, pendingSubtreeJob: job } = document.getElementById('creatives')?.dataset || {}
  return [...(id && job ? new Map(pending).set(id, job) : pending)]
}

export function visibleNodes(container, nodes) {
  return nodes.filter(({ id }) => !pending.has(String(id)) && container.dataset.pendingSubtreeId !== String(id))
}
