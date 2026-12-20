// Fixed-size slots bound storage without retaining document URLs or account IDs.
// A collision is a miss: Rails compares the entire authorized representation.
const database = 'collavre-tree-v1'
let generation = 0

export function clearTreeSnapshots() {
  generation++
  try {
    indexedDB.deleteDatabase(database)
  } catch {
    // Storage restrictions must never interrupt logout.
  }
}

const slots = 16
const maxBytes = 2 * 1024 * 1024

function access(slot, value) {
  return new Promise((resolve, reject) => {
    const open = indexedDB.open(database, 1)
    open.onupgradeneeded = () => open.result.createObjectStore('snapshots')
    open.onerror = open.onblocked = () => reject(new Error('Snapshot unavailable'))
    open.onsuccess = () => {
      const db = open.result
      try {
        const tx = db.transaction('snapshots', value ? 'readwrite' : 'readonly')
        const store = tx.objectStore('snapshots')
        const request = value ? store.put(value, slot) : store.get(slot)
        tx.oncomplete = () => resolve(request.result)
        tx.onabort = () => reject(tx.error)
      } catch (error) {
        reject(error)
      } finally {
        db.close()
      }
    }
  })
}

async function hash(bytes) {
  const digest = await crypto.subtle.digest('SHA-256', bytes)
  return Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, '0')).join('')
}

function importKey(response, usage) {
  const raw = Uint8Array.from(atob(response.headers.get('X-Tree-Key')), c => c.charCodeAt(0))
  return crypto.subtle.importKey('raw', raw, 'AES-GCM', false, [usage])
}

async function save(response, slot, version, started) {
  const bytes = await response.arrayBuffer()
  if (bytes.byteLength > maxBytes) return
  const iv = crypto.getRandomValues(new Uint8Array(12))
  const key = await importKey(response, 'encrypt')
  const ciphertext = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, bytes)
  if (generation !== started) return
  await access(slot, { version, ciphertext, iv })
}

async function restore(response, snapshot) {
  const key = await importKey(response, 'decrypt')
  const bytes = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: snapshot.iv }, key, snapshot.ciphertext)
  // Never trust persisted markup without checking the server's current digest.
  if (await hash(bytes) !== response.headers.get('X-Tree-Digest')) throw new Error('Stale snapshot')
  return new Response(bytes, { headers: { 'Content-Type': 'application/json' } })
}

async function validatedFetch(url, options, { slot, snapshot, started }) {
  const tag = /^[a-f0-9]{64}$/.test(snapshot?.version) ? snapshot.version : 'miss'
  const headers = { ...options.headers, 'X-Tree-Snapshot': tag }
  const response = await fetch(url, { ...options, headers, cache: 'no-store' })
  const version = response.headers.get('X-Tree-Version')
  if (response.status === 401 || response.status === 403) clearTreeSnapshots()
  if (response.status === 204) {
    try {
      if (version === tag) return await restore(response, snapshot)
    } catch {
      // Corrupt or evicted entry. Retry once without conditional headers.
    }
    return fetch(url, options)
  }
  if (response.ok && version) save(response.clone(), slot, version, started).catch(() => {})
  return response
}

async function lookup(url, options, user) {
  const started = generation
  const input = [user, url, options.headers['X-Tree-Page']].join('|')
  const id = await hash(new TextEncoder().encode(input))
  const slot = parseInt(id.slice(0, 2), 16) % slots
  return { slot, started, snapshot: await access(slot) }
}

export function fetchTree(url, options) {
  const user = document.body?.dataset.currentUserId
  if (!user || !globalThis.crypto?.subtle) return fetch(url, options)
  // Start the storage timeout after yielding. On first paint a long
  // synchronous render can otherwise expire it before IndexedDB gets a turn.
  return Promise.race([
    lookup(url, options, user).catch(() => null),
    new Promise(resolve => setTimeout(() => setTimeout(() => resolve(null), 40), 0)),
  ]).then(entry => entry ? validatedFetch(url, options, entry) : fetch(url, options))
}
