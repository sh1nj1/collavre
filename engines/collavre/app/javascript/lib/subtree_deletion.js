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

export function visibleNodes(container, nodes) {
  return nodes.filter(({ id }) => !pending.has(String(id)) && container.dataset.pendingSubtreeId !== String(id))
}
