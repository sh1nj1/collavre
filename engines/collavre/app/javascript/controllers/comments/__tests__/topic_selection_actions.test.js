/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { select, restoreSelection } from '../topic_selection_actions'

test('restoring an explicit empty override preserves the remote preference', () => {
  const host = { overrideTopicId: '', serverLastTopicId: '4', hasDeepLinkSelection: true, selectTopic: jest.fn() }
  restoreSelection(host, { keepEmptySelection: false })
  expect(host.selectTopic).toHaveBeenCalledWith('', { pick: false, persist: false })
})

test.each([false, true])('a second click edits only a writable topic (read-only %s)', readOnly => {
  const button = document.createElement('button')
  button.dataset.id = '4'
  const host = {
    currentTopicId: 4, canManageTopics: true, topics: [{ id: 4, read_only: readOnly }],
    showEditInput: jest.fn(), selectTopic: jest.fn(),
  }
  select(host, { target: button, currentTarget: button })
  if (readOnly) {
    expect(host.showEditInput).not.toHaveBeenCalled()
    expect(host.selectTopic).toHaveBeenCalledWith('4', { userInitiated: true })
  } else {
    expect(host.showEditInput).toHaveBeenCalledWith(button, '4')
    expect(host.selectTopic).not.toHaveBeenCalled()
  }
})
