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
