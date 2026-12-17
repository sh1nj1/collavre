/** @jest-environment node */
import { jest } from '@jest/globals'

const handlers = {}
const showNotification = jest.fn()
const openWindow = jest.fn()
const matchAll = jest.fn()

beforeAll(async () => {
  global.self = {
    addEventListener: (name, handler) => { handlers[name] = handler },
    registration: { showNotification },
    location: { origin: 'https://example.org' },
    clients: { matchAll, openWindow }
  }
  await import('../../views/pwa/service-worker.js')
})
afterAll(() => { delete global.self })
beforeEach(() => {
  jest.clearAllMocks()
  showNotification.mockResolvedValue(undefined)
  matchAll.mockResolvedValue([])
})

function dispatch(name, event) {
  let promise
  handlers[name]({ ...event, waitUntil: task => { promise = task } })
  return promise
}

function click(data) {
  const close = jest.fn()
  const task = dispatch('notificationclick', { notification: { data, close } })
  expect(close).toHaveBeenCalled()
  return task
}

test.each([
  { notification: { title: 'A' }, data: { path: '/inbox?id=2' } },
  { notification: { title: 'A', data: { path: '/inbox?id=2' } } },
  { notification: { title: 'A', click_action: '/inbox?id=2' } }
])('opens the exact notification link for %j', async payload => {
  await dispatch('push', { data: { json: () => payload } })
  const [title, options] = showNotification.mock.calls[0]
  expect(title).toBe('A')
  await click(options.data)
  expect(openWindow).toHaveBeenCalledWith('https://example.org/inbox?id=2')
})

test('focuses only the matching deep link', async () => {
  const focus = jest.fn()
  const other = jest.fn()
  matchAll.mockResolvedValue([
    { url: 'https://example.org/inbox?id=1', focus: other },
    { url: 'https://example.org/inbox?id=2', focus }
  ])
  await click({ path: '/inbox?id=2' })
  expect(focus).toHaveBeenCalled()
  expect(other).not.toHaveBeenCalled()
  expect(openWindow).not.toHaveBeenCalled()
})

test('ignores empty or invalid messages and unavailable destinations', async () => {
  dispatch('push', {})
  dispatch('push', { data: { json: () => JSON.parse('{') } })
  dispatch('push', { data: { json: () => ({}) } })
  expect(showNotification).not.toHaveBeenCalled()
  await click()
  await click({ path: 'https://[' })
  await click({ path: 'https://other.example.org/' })
  expect(matchAll).not.toHaveBeenCalled()
})

test('handles display failures', async () => {
  const error = jest.spyOn(console, 'error').mockImplementation(() => {})
  try {
    showNotification.mockRejectedValueOnce(new Error('Unavailable'))
    await dispatch('push', { data: { json: () => ({ notification: { title: 'A' } }) } })
    expect(error).toHaveBeenCalled()
  } finally {
    error.mockRestore()
  }
})
