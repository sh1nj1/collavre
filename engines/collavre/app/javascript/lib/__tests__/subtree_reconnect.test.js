/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'

const csrfFetch = jest.fn()
jest.unstable_mockModule('../api/csrf_fetch', () => ({ default: csrfFetch }))

const { acknowledgeDelete, finishDelete, visibleNodes } = await import('../subtree_deletion')
const { applySubtreeResult, reconcileDeletes } = await import('../subtree_result')

const updateProgress = jest.fn()
const apply = result => applySubtreeResult(result, updateProgress)
const answer = result => ({ status: 200, ok: true, json: async () => result })
const stillQueued = { status: 204, ok: true }
const isVisible = id => visibleNodes(document.getElementById('creatives'), [{ id }]).length === 1

let invalidate

beforeEach(() => {
  csrfFetch.mockReset()
  updateProgress.mockReset()
  document.body.innerHTML = '<div id="creatives"></div>'
  invalidate = jest.fn()
  document.addEventListener('workspace-tree:invalidate', invalidate)
})

afterEach(() => {
  document.removeEventListener('workspace-tree:invalidate', invalidate)
  jest.useRealTimers()
})

test('a failure missed while disconnected brings the creative back', async () => {
  acknowledgeDelete(1, 'missed-failure')
  expect(isVisible(1)).toBe(false)
  csrfFetch.mockResolvedValue(answer({ id: 1, ids: [], job_id: 'missed-failure' }))

  await reconcileDeletes(apply)

  expect(csrfFetch.mock.calls[0][0]).toBe('/creatives/subtree_deletions/missed-failure')
  expect(isVisible(1)).toBe(true)
  expect(invalidate.mock.calls[0][0].detail.failedSubtreeId).toBe('1')

  // The same outcome delivered late must not recover, or alert, twice.
  await apply({ id: 1, ids: [], job_id: 'missed-failure' })
  expect(invalidate).toHaveBeenCalledTimes(1)
  await reconcileDeletes(apply)
  expect(csrfFetch).toHaveBeenCalledTimes(1)
})

test('a completion missed while disconnected updates the ancestors', async () => {
  acknowledgeDelete(2, 'missed-success')
  const ancestors = [{ id: 5, progress: 1 }]
  csrfFetch.mockResolvedValue(answer({ id: 2, ids: [2, 3], job_id: 'missed-success', ancestors }))
  await reconcileDeletes(apply)
  expect(updateProgress).toHaveBeenCalledWith(ancestors)
  expect(invalidate).not.toHaveBeenCalled()
})

test('only a success read back from the server refetches the list, after it is applied', async () => {
  const steps = []
  const refetch = event => steps.push(event.detail)
  updateProgress.mockImplementation(() => steps.push('applied'))
  document.addEventListener('creative-sync:refetch', refetch)

  await apply({ id: 20, ids: [20], job_id: 'streamed', ancestors: [] })
  expect(steps).toEqual(['applied'])

  acknowledgeDelete(21, 'read-back')
  csrfFetch.mockResolvedValue(answer({ id: 21, ids: [21], job_id: 'read-back', ancestors: [] }))
  await reconcileDeletes(apply)
  document.removeEventListener('creative-sync:refetch', refetch)

  expect(steps).toEqual(['applied', 'applied', { reconnect: true }])
})

test('a delete that is still queued stays hidden', async () => {
  acknowledgeDelete(3, 'queued')
  csrfFetch.mockResolvedValue(stillQueued)
  await reconcileDeletes(apply)
  expect(csrfFetch).toHaveBeenCalledTimes(1)
  expect(isVisible(3)).toBe(false)
  finishDelete({ id: 3, ids: [3], job_id: 'queued' })
})

test('a page rendered with a pending root is reconciled too', async () => {
  const tree = document.getElementById('creatives')
  tree.dataset.pendingSubtreeId = '4'
  tree.dataset.pendingSubtreeJob = 'rendered'
  csrfFetch.mockResolvedValue(answer({ id: 4, ids: [], job_id: 'rendered' }))
  await reconcileDeletes(apply)
  expect(isVisible(4)).toBe(true)
})

test('an answer for a delete the stream already settled is ignored', async () => {
  acknowledgeDelete(6, 'raced')
  csrfFetch.mockImplementation(async () => {
    finishDelete({ id: 6, ids: [], job_id: 'raced' })
    acknowledgeDelete(6, 'retry')
    return answer({ id: 6, ids: [], job_id: 'raced' })
  })
  await reconcileDeletes(apply)
  expect(isVisible(6)).toBe(false)
  expect(invalidate).not.toHaveBeenCalled()
  finishDelete({ id: 6, ids: [6], job_id: 'retry' })
})

test('a request that fails right after reconnecting is retried', async () => {
  jest.useFakeTimers()
  acknowledgeDelete(7, 'flaky')
  csrfFetch
    .mockRejectedValueOnce(new Error('network'))
    .mockResolvedValueOnce({ status: 503, ok: false })
    .mockResolvedValue(answer({ id: 7, ids: [], job_id: 'flaky' }))
  const done = reconcileDeletes(apply)
  await jest.advanceTimersByTimeAsync(10000)
  await done
  expect(csrfFetch).toHaveBeenCalledTimes(3)
  expect(isVisible(7)).toBe(true)
})

test('retries are bounded and leave the delete for the next reconnect', async () => {
  jest.useFakeTimers()
  acknowledgeDelete(8, 'down')
  csrfFetch.mockRejectedValue(new Error('network'))
  const done = reconcileDeletes(apply)
  await jest.advanceTimersByTimeAsync(60000)
  await done
  expect(csrfFetch).toHaveBeenCalledTimes(3)
  expect(isVisible(8)).toBe(false)
  finishDelete({ id: 8, ids: [8], job_id: 'down' })
})

function restoreSnapshot(id, job) {
  document.body.innerHTML = `<div id="creatives" data-pending-subtree-id="${id}" data-pending-subtree-job="${job}"></div>`
}

test('a marker restored from history is cleared by an outcome already seen', async () => {
  const failure = { id: 10, ids: [], job_id: 'seen' }
  await apply(failure)
  restoreSnapshot(10, 'seen')
  expect(isVisible(10)).toBe(false)
  csrfFetch.mockResolvedValue(answer(failure))
  await reconcileDeletes(apply)
  expect(isVisible(10)).toBe(true)
  expect(invalidate).toHaveBeenCalledTimes(2)
})

test('a restored marker neither hides nor cancels a newer delete of the same creative', async () => {
  acknowledgeDelete(11, 'newer')
  restoreSnapshot(11, 'older')
  csrfFetch.mockImplementation(async url => (url.endsWith('older') ? answer({ id: 11, ids: [], job_id: 'older' }) : stillQueued))
  await reconcileDeletes(apply)
  expect(csrfFetch).toHaveBeenCalledTimes(2)
  expect(document.getElementById('creatives').dataset.pendingSubtreeId).toBeUndefined()
  expect(invalidate).not.toHaveBeenCalled()
  expect(isVisible(11)).toBe(false)
  await apply({ id: 11, ids: [], job_id: 'newer' })
  expect(isVisible(11)).toBe(true)
})
