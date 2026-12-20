/** @jest-environment node */
import { jest } from '@jest/globals'
import { IDBFactory } from 'fake-indexeddb'
import { createHash } from 'node:crypto'
import { fetchTree } from '../tree_snapshot'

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
  const first = await fetchTree(url, options)
  expect(await first.text()).toBe(body)
  expect(fetch.mock.calls[0][1].headers['X-Tree-Snapshot']).toBe('miss')
  // Encryption and persistence are off the rendering path.
  for (let attempt = 0; attempt < 20; attempt++) {
    await new Promise(resolve => setTimeout(resolve, 10))
    if ((await indexedDB.databases()).length && fetch.mock.calls.length > 1) break
    await fetchTree(url, options)
  }
  fetch.mockClear()
  fetch.mockResolvedValueOnce(new Response(null, {
    status: 204, headers: { ...headers, 'X-Tree-Digest': valid ? headers['X-Tree-Digest'] : 'stale' },
  }))
  expect(await (await fetchTree(url, options)).text()).toBe(body)
  expect(fetch.mock.calls[0][1].headers['X-Tree-Snapshot']).toBe(headers['X-Tree-Version'])
  expect(fetch).toHaveBeenCalledTimes(valid ? 1 : 2)
})

test('a denial never serves stale data', async () => {
  fetch.mockResolvedValueOnce(new Response('denied', { status: 403 }))
  expect((await fetchTree(url, options)).status).toBe(403)
})
