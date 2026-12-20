/** @jest-environment node */
import { jest } from '@jest/globals'
import { IDBFactory } from 'fake-indexeddb'
import { createHash } from 'node:crypto'
import { fetchTree, clearTreeSnapshots } from '../tree_snapshot'

const url = '/creatives?id=8'
const options = { headers: { Accept: 'application/json' } }
const body = JSON.stringify({ creatives: [{ id: 1 }] })
const headers = {
  'X-Tree-Version': '1'.repeat(64),
  'X-Tree-Key': Buffer.alloc(32, 2).toString('base64'),
  'X-Tree-Digest': createHash('sha256').update(body).digest('hex'),
}

beforeEach(() => {
  global.document = { body: { dataset: { currentUserId: '7' } } }
  global.indexedDB = new IDBFactory()
  global.fetch = jest.fn().mockImplementation(() => Promise.resolve(new Response(body, { headers })))
})

test('anonymous visits and unavailable storage use normal fetch', async () => {
  delete document.body.dataset.currentUserId
  await fetchTree(url, options)
  document.body.dataset.currentUserId = '7'
  indexedDB.open = () => { throw new Error('disabled') }
  await fetchTree(url, options)
  expect(fetch.mock.calls).toEqual([[url, options], [url, options]])
})

test.each([true, false])('authenticated snapshot with matching digest = %s', async valid => {
  await prime()
  fetch.mockResolvedValueOnce(new Response(null, {
    status: 204, headers: { ...headers, 'X-Tree-Digest': valid ? headers['X-Tree-Digest'] : 'stale' },
  }))
  expect(await (await fetchTree(url, options)).text()).toBe(body)
  expect(fetch.mock.calls[0][1].headers['X-Tree-Snapshot']).toBe(headers['X-Tree-Version'])
  expect(fetch).toHaveBeenCalledTimes(valid ? 1 : 2)
})

test('a denial never serves stale data', async () => {
  await prime()
  fetch.mockResolvedValueOnce(new Response('denied', { status: 403 }))
  expect((await fetchTree(url, options)).status).toBe(403)
})

async function prime() {
  expect(await (await fetchTree(url, options)).text()).toBe(body)
  expect(fetch.mock.calls[0][1].headers['X-Tree-Snapshot']).toBe('miss')
  // Wait for the asynchronous write without depending on a fixed delay.
  for (let attempt = 0; attempt < 50; attempt++) {
    await new Promise(resolve => setTimeout(resolve, 10))
    fetch.mockResolvedValueOnce(new Response(body))
    await fetchTree(url, options)
    if (fetch.mock.lastCall[1].headers['X-Tree-Snapshot'] === headers['X-Tree-Version']) {
      fetch.mockClear()
      return
    }
  }
  throw new Error('Snapshot was not persisted')
}

test('logout discards the stored snapshot', async () => {
  await prime()
  clearTreeSnapshots()
  await fetchTree(url, options)
  expect(fetch.mock.lastCall[1].headers['X-Tree-Snapshot']).toBe('miss')
})

test('an incompatible database falls back without hanging navigation', async () => {
  await new Promise(resolve => {
    const open = indexedDB.open('collavre-tree-v1', 1)
    open.onsuccess = () => {
      open.result.close()
      resolve()
    }
  })
  await fetchTree(url, options)
  expect(fetch).toHaveBeenCalledWith(url, options)
})

test('a blocked database cannot stall rendering', async () => {
  indexedDB.open = () => ({})
  await fetchTree(url, options)
  expect(fetch).toHaveBeenCalledWith(url, options)
})

test('the storage budget starts after the startup task yields', async () => {
  jest.useFakeTimers()
  try {
    indexedDB.open = () => ({})
    const request = fetchTree(url, options)
    // Run the already queued timer, as if it were overdue after a long task.
    await jest.advanceTimersToNextTimerAsync()
    expect(fetch).not.toHaveBeenCalled()
    await jest.advanceTimersByTimeAsync(40)
    await request
    expect(fetch).toHaveBeenCalledWith(url, options)
  } finally {
    jest.useRealTimers()
  }
})
