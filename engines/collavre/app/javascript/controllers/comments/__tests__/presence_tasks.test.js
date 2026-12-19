/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { clearChannelChips, refreshChannelChips, cancelAgentTask } from '../presence_tasks'

const originalFetch = global.fetch
const settle = () => new Promise(resolve => setTimeout(resolve, 0))
afterEach(() => {
  global.fetch = originalFetch
  jest.restoreAllMocks()
})

test.each([true, false])('new channels follow the right edge only when already there (%s)', async atEnd => {
  const row = document.createElement('div')
  row.innerHTML = '<div data-topic-id="2">old</div>'
  const host = {
    creativeId: '8', hasChannelChipsTarget: true, channelChipsTarget: row.firstChild,
    application: { getControllerForElementAndIdentifier: () => ({ currentTopicId: '9' }) },
    scrollRowElement: row, scrollRowToEnd: jest.fn(), isScrollRowAtEnd: () => atEnd,
  }
  host.clearChannelChips = () => clearChannelChips(host)
  refreshChannelChips(host, null)
  expect(row.textContent).toBe('')
  expect(host.channelChipsTarget.dataset.topicId).toBeUndefined()
  global.fetch = jest.fn().mockResolvedValue({ ok: true, text: async () => '<div class="channel-chip">PR</div>' })
  refreshChannelChips(host, '2')
  expect(fetch).not.toHaveBeenCalled()
  refreshChannelChips(host, 9)
  await settle()
  expect(row.textContent).toBe('PR')
  expect(host.scrollRowToEnd).toHaveBeenCalledTimes(atEnd ? 1 : 0)
})

test('a rejected cancellation leaves the task registered', async () => {
  const warn = jest.spyOn(console, 'warn').mockImplementation(() => {})
  global.fetch = jest.fn().mockRejectedValue(new Error('offline'))
  const host = { dropAgentTask: jest.fn() }
  cancelAgentTask(host, 1, 4)
  await settle()
  expect(host.dropAgentTask).not.toHaveBeenCalled()
  expect(warn).toHaveBeenCalled()
})

test('a failed chip reload preserves the previous chips', async () => {
  const warn = jest.spyOn(console, 'warn').mockImplementation(() => {})
  global.fetch = jest.fn().mockRejectedValueOnce(new Error('offline'))
  const target = document.createElement('div')
  target.textContent = 'PR'
  refreshChannelChips({
    creativeId: 3, hasChannelChipsTarget: true, channelChipsTarget: target,
    application: { getControllerForElementAndIdentifier: () => ({ currentTopicId: 4 }) },
  }, 4)
  await settle()
  expect(warn).toHaveBeenCalled()
  expect(target.textContent).toBe('PR')
})

test.each(['topic', 'creative', 'detached', 'newer', 'cleared'])('ignores stale chip HTML after %s', async reason => {
  const warn = jest.spyOn(console, 'warn').mockImplementation(() => {})
  const row = document.createElement('div')
  row.innerHTML = '<div>original</div>'
  const topics = { currentTopicId: '9' }
  const owner = {
    creativeId: '8', hasChannelChipsTarget: true, channelChipsTarget: row.firstChild,
    application: { getControllerForElementAndIdentifier: () => topics },
    scrollRowElement: row, isScrollRowAtEnd: () => false,
  }
  global.fetch = jest.fn().mockResolvedValueOnce({ ok: true, text: async () => '<div>stale</div>' })
    .mockResolvedValueOnce({ ok: true, text: async () => '<div>latest</div>' })
  refreshChannelChips(owner, 9)
  if (reason === 'topic') topics.currentTopicId = '10'
  if (reason === 'creative') owner.creativeId = '11'
  if (reason === 'detached') row.replaceChildren()
  if (reason === 'newer') refreshChannelChips(owner, 9)
  if (reason === 'cleared') clearChannelChips(owner)
  await settle()
  expect(row.textContent).toBe({ topic: 'original', creative: 'original', detached: '', newer: 'latest', cleared: '' }[reason])
  expect(warn).not.toHaveBeenCalled()
})
