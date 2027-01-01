// The stream and HTTP response can arrive in either order. Other tabs see
// only the stream, so retain a bounded history keyed by the individual job.
const outcomes = new Map()
const pending = new Map()
// A tree read before the delete committed can arrive after its outcome. IDs are
// never reused, so a deleted creative stays hidden for the life of the page.
const deleted = new Set()

export function acknowledgeDelete(id, job) {
  const result = outcomes.get(job)
  if (result) return result
  if (job) {
    pending.set(String(id), job)
    // The outcome may have been sent while the stream was down, and the stream
    // may have reconnected before this acknowledgement gave it a job to ask about.
    document.dispatchEvent(new CustomEvent('creative-subtree:acknowledged'))
  }
  return null
}

// Returns whether the outcome still has to be applied to the page.
export function finishDelete(result) {
  const { id, job_id: job } = result
  const key = String(id)
  // Reconnecting can deliver one outcome twice, by stream and by request. A page
  // restored from history can still be marked by a delete that ended long ago.
  const repeated = Boolean(job) && outcomes.get(job)?.ids.length === result.ids.length
  if (!clearMarker(key, job) && repeated) return false
  if (job) {
    outcomes.set(job, result)
    if (outcomes.size > 100) outcomes.delete(outcomes.keys().next().value)
  }
  // A failure must not reveal a creative that a newer delete is still removing.
  if (!result.ids.length && pendingDeletes().some(([other, otherJob]) => other === key && otherJob !== job)) return false
  pending.delete(key)
  result.ids.forEach(creativeId => deleted.add(String(creativeId)))
  return true
}

function clearMarker(id, job) {
  const tree = document.getElementById('creatives')
  if (tree?.dataset.pendingSubtreeId !== id || tree.dataset.pendingSubtreeJob !== job) return false
  delete tree.dataset.pendingSubtreeId
  return true
}

// [creative id, job id] of every delete whose outcome this page still waits for.
// A restored page's marker can name an older job than the one tracked here.
export function pendingDeletes() {
  const { pendingSubtreeId: id, pendingSubtreeJob: job } = document.getElementById('creatives')?.dataset || {}
  const marked = id && job && pending.get(id) !== job ? [[id, job]] : []
  return [...pending, ...marked]
}

export function visibleNodes(container, nodes) {
  return nodes.filter(({ id }) => {
    const key = String(id)
    return !pending.has(key) && !deleted.has(key) && container.dataset.pendingSubtreeId !== key
  })
}
