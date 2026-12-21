// Turbo replaces controllers between chunks. Keep a short-lived record by
// comment id, releasing the view callback immediately on disconnect.
const streams = new Map()
const IDLE_MS = 10000

export function isStreaming(id) {
  return streams.has(id)
}

export function finishStream(id) {
  const stream = streams.get(id)
  if (!stream) return
  clearTimeout(stream.timeout)
  streams.delete(id)
}

export function trackStream(id, onIdle) {
  finishStream(id)
  const stream = { onIdle }
  stream.timeout = setTimeout(() => {
    streams.delete(id)
    stream.onIdle?.()
  }, IDLE_MS)
  streams.set(id, stream)
  return () => { stream.onIdle = null }
}
