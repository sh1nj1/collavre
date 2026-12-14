/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import QuotaRecheckController from '../quota_recheck_controller'

describe('Quota notice rerouting', () => {
  const originalFetch = global.fetch
  let controller

  beforeEach(() => {
    document.body.innerHTML = '<button data-task-id="72" data-reroute="Accepted" data-checking="Routing" data-failed="Unavailable">Reroute</button>'
    controller = new QuotaRecheckController({ scope: { element: document.querySelector('button') } })
    global.fetch = jest.fn()
  })

  afterEach(() => {
    controller.disconnect()
    global.fetch = originalFetch
    jest.useRealTimers()
  })

  test('submits once and keeps an accepted request disabled', async () => {
    global.fetch.mockResolvedValue({ headers: new Headers(), status: 202 })
    await controller.check(new Event('click'))
    await controller.check(new Event('click'))
    expect(global.fetch).toHaveBeenCalledTimes(1)
    expect(global.fetch).toHaveBeenCalledWith('/tasks/72/reroute_quota', expect.objectContaining({ method: 'POST' }))
    expect(controller.element.textContent).toBe('Accepted')
    expect(controller.element.disabled).toBe(true)
  })

  test('allows retry after an unavailable route', async () => {
    jest.useFakeTimers()
    global.fetch.mockResolvedValue({ headers: new Headers(), status: 409 })
    await controller.check(new Event('click'))
    expect(controller.element.textContent).toBe('Unavailable')
    jest.advanceTimersByTime(3000)
    expect(controller.element.textContent).toBe('Reroute')
    expect(controller.element.disabled).toBe(false)
  })
})
