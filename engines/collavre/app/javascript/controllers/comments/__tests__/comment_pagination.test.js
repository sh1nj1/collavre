/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { loadNewerComments } from '../comment_pagination'

test('an empty newer page stops pagination without replacing existing messages', async () => {
  const host = {
    creativeId: 8, getMaxId: () => 10, paginationRequestContext: () => ({}),
    isCurrentPaginationContext: () => true, fetchComments: jest.fn().mockResolvedValue('  '),
    listTarget: document.createElement('div'),
  }
  host.listTarget.textContent = 'existing'
  loadNewerComments(host)
  await new Promise(resolve => setTimeout(resolve, 0))
  expect(host.loadingNewer).toBe(false)
  expect(host.allNewerLoaded).toBe(true)
  expect(host.listTarget.textContent).toBe('existing')
  loadNewerComments(host)
  expect(host.fetchComments).toHaveBeenCalledTimes(1)
})
