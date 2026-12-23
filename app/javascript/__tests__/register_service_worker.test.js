/**
 * @jest-environment jsdom
 */

import { jest } from '@jest/globals'

const isSupported = jest.fn()
const initializeApp = jest.fn(() => ({}))
const getMessaging = jest.fn(() => ({}))
const getToken = jest.fn(() => Promise.resolve(null))

jest.unstable_mockModule('firebase/app', () => ({ initializeApp }))
jest.unstable_mockModule('firebase/messaging', () => ({ getMessaging, getToken, isSupported }))
jest.unstable_mockModule('collavre/lib/utils/dialog', () => ({ confirmDialog: jest.fn() }))

const flush = () => new Promise((resolve) => setTimeout(resolve, 0))

describe('register_service_worker messaging support check', () => {
  beforeAll(async () => {
    document.head.innerHTML = '<meta name="notifications-enabled" content="true">'
    Object.defineProperty(navigator, 'serviceWorker', {
      value: { register: jest.fn(() => Promise.resolve({})) },
      configurable: true
    })
    global.Notification = { permission: 'granted' }
    window.firebaseConfig = { vapidKey: 'vapid' }
    await import('../register_service_worker.js')
  })

  beforeEach(() => {
    jest.clearAllMocks()
  })

  test('skips Firebase setup when messaging is not supported', async () => {
    isSupported.mockResolvedValue(false)
    const warnSpy = jest.spyOn(console, 'warn').mockImplementation(() => {})

    window.dispatchEvent(new Event('turbo:load'))
    await flush()

    expect(isSupported).toHaveBeenCalled()
    expect(warnSpy).toHaveBeenCalledWith('Notifications not supported')
    expect(initializeApp).not.toHaveBeenCalled()
    warnSpy.mockRestore()
  })

  test('initializes Firebase when messaging is supported', async () => {
    isSupported.mockResolvedValue(true)

    window.dispatchEvent(new Event('turbo:load'))
    await flush()

    expect(initializeApp).toHaveBeenCalledWith(window.firebaseConfig)
    expect(getToken).toHaveBeenCalled()
  })

  describe('device registration', () => {
    const load = async () => {
      window.dispatchEvent(new Event('turbo:load'))
      await flush()
      await flush()
    }

    beforeEach(() => {
      document.head.insertAdjacentHTML('beforeend', '<meta name="csrf-token" content="t"><meta name="app-version" content="1">')
      localStorage.removeItem('fcm_token')
      document.body.dataset.currentUserId = '1'
      isSupported.mockResolvedValue(true)
      getToken.mockResolvedValue('token')
      global.fetch = jest.fn().mockResolvedValue({ ok: true })
    })

    afterEach(() => {
      getToken.mockResolvedValue(null)
      delete document.body.dataset.currentUserId
    })

    test('registers once per user of the browser', async () => {
      await load()
      await load()
      expect(fetch).toHaveBeenCalledTimes(1)
      document.body.dataset.currentUserId = '2'
      await load()
      expect(fetch).toHaveBeenCalledTimes(2)
    })

    test.each([
      ['refused', () => Promise.resolve({ ok: false })],
      ['redirected', () => Promise.resolve({ ok: true, redirected: true })],
      ['unreachable', () => Promise.reject(new Error('offline'))],
    ])('tries again after a %s registration', async (_label, answer) => {
      const log = jest.spyOn(console, 'error').mockImplementation(() => {})
      fetch.mockImplementationOnce(answer)
      await load()
      await load()
      expect(fetch).toHaveBeenCalledTimes(2)
      await load()
      expect(fetch).toHaveBeenCalledTimes(2)
      log.mockRestore()
    })
  })
})
