/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import '../plans_timeline'

test('scroll bursts update labels once without rewriting bar geometry', () => {
  jest.useFakeTimers()
  const frame = jest.spyOn(window, 'requestAnimationFrame')
  const container = document.createElement('div')
  document.body.append(container)
  const today = Date.now()
  container.dataset.startDate = new Date(today - 86400000 * 30).toISOString()
  container.dataset.endDate = new Date(today + 86400000 * 30).toISOString()
  container.dataset.plans = JSON.stringify([{ created_at: today, target_date: today + 86400000 * 5, progress: 0 }])
  window.initPlansTimeline(container)
  Object.defineProperty(container.firstChild, 'scrollWidth', { value: 4800 })
  const bar = container.querySelector('.plan-bar')
  const observer = new MutationObserver(() => {})
  observer.observe(bar, { attributes: true })
  for (const left of [2450, 2500]) {
    container.scrollLeft = left
    container.dispatchEvent(new Event('scroll'))
  }
  expect(frame).toHaveBeenCalledTimes(1)
  jest.advanceTimersToNextFrame()
  expect(bar.querySelector('.plan-label').style.left).toBe('102px')
  expect(observer.takeRecords()).toHaveLength(0)
  observer.disconnect()
  frame.mockRestore()
  jest.useRealTimers()
})

const settle = () => new Promise(resolve => setTimeout(resolve, 0))

function timeline() {
  document.body.innerHTML = '<button id="chip-registrations"></button><div id="plans-timeline"></div>'
  const container = document.getElementById('plans-timeline')
  const now = Date.now()
  container.dataset.startDate = new Date(now - 86400000 * 30).toISOString()
  container.dataset.endDate = new Date(now + 86400000 * 30).toISOString()
  container.dataset.plans = JSON.stringify([{ id: 1, created_at: now, target_date: now, progress: 0 }])
  return container
}

test('a failed window keeps its bars and can be requested again', async () => {
  const log = jest.spyOn(console, 'error').mockImplementation(() => {})
  const container = timeline()
  window.initPlansTimeline(container)
  global.fetch = jest.fn().mockResolvedValue({ ok: false, status: 500, json: async () => ({ error: 'boom' }) })
  document.getElementById('chip-registrations').click()
  await settle()
  expect(container.querySelectorAll('.plan-bar')).toHaveLength(1)
  expect(container.dataset.lastLoadedDate).toBe('')
  expect(log).toHaveBeenCalledWith(expect.objectContaining({ message: 'Failed to load plans: 500' }))
  log.mockRestore()
})

test('an initialized timeline is marked ready in the DOM', () => {
  const container = timeline()
  window.initPlansTimeline(container)
  expect(container.dataset.initialized).toBe('true')
})

test('a timeline that left the page stops listening for new plans', () => {
  const container = timeline()
  window.initPlansTimeline(container)
  container.remove()
  const removed = jest.spyOn(document, 'removeEventListener')
  const plan = { id: 2, created_at: Date.now(), target_date: Date.now(), progress: 0 }
  document.dispatchEvent(new CustomEvent('plan:created', { detail: plan }))
  expect(container.querySelectorAll('.plan-bar')).toHaveLength(1)
  expect(removed).toHaveBeenCalledWith('plan:created', expect.any(Function))
  removed.mockRestore()
})

test('a copy restored from the page cache is set up afresh', () => {
  const container = timeline()
  window.initPlansTimeline(container)
  const restored = container.cloneNode(true)
  container.replaceWith(restored)
  const listen = jest.spyOn(restored, 'addEventListener')
  window.initPlansTimeline(restored)
  window.initPlansTimeline(restored)
  expect(listen).toHaveBeenCalledTimes(1)
  expect(restored.dataset.initialized).toBe('true')
  expect(restored.querySelectorAll('.timeline-scroll')).toHaveLength(1)
  expect(restored.querySelectorAll('.plan-bar')).toHaveLength(1)
})
