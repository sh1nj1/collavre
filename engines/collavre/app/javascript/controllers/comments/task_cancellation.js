import csrfFetch from '../../lib/api/csrf_fetch'

// The message and the presence indicator can both stop the same task.
const pending = new Map()

export function cancelTask(taskId) {
  const id = String(taskId)
  if (!pending.has(id)) {
    const request = csrfFetch(`/tasks/${id}/cancel`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
    }).finally(() => pending.delete(id))
    pending.set(id, request)
  }
  return pending.get(id)
}
