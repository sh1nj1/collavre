/**
 * @jest-environment jsdom
 */

import { jest } from '@jest/globals'
import csrfFetch, { refreshCsrfToken } from '../csrf_fetch'

describe('refreshCsrfToken', () => {
  afterEach(() => {
    delete global.fetch
  })

  test('marks the refresh as a prefetch and passes through cancellation', async () => {
    const signal = new AbortController().signal
    const fetchMock = jest.fn().mockResolvedValue({ headers: new Headers() })
    global.fetch = fetchMock

    await refreshCsrfToken({ signal })

    expect(fetchMock).toHaveBeenCalledWith(window.location.href, {
      method: 'HEAD',
      credentials: 'same-origin',
      headers: { 'X-Sec-Purpose': 'prefetch' },
      signal,
    })
  })
})

test('csrfFetch updates the token by default and keeps its options private', async () => {
  document.head.innerHTML = '<meta name="csrf-token" content="initial">'
  global.fetch = jest.fn().mockResolvedValue({ headers: new Headers({ 'X-CSRF-Token': 'fresh' }) })
  try {
    await csrfFetch('/example')
    expect(document.querySelector('meta').content).toBe('fresh')
    await csrfFetch('/example', { updateToken: false })
    expect(global.fetch.mock.calls[1][1]).not.toHaveProperty('updateToken')
    expect(global.fetch.mock.calls[1][1].headers.get('X-CSRF-Token')).toBe('fresh')
  } finally {
    document.head.innerHTML = ''
    delete global.fetch
  }
})
