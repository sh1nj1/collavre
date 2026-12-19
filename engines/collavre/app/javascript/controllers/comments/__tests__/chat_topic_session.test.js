/** @jest-environment jsdom */
import { acceptTopicChange, applyFormTopic, resetFormTopic, resolveServerTopic } from '../chat_topic_session'

test('a server deep link changes the form without reloading the highlighted list', () => {
  const form = { currentTopicId: 'old', _mainTopicId: '10' }
  resetFormTopic(form)
  expect(form).toEqual({ currentTopicId: '', _mainTopicId: null })
  const list = { currentTopicId: 'old', listTarget: document.createElement('div') }
  const topicsController = {
    setOverrideTopicId(id) { this.override = id },
    selectTopic(topicId) {
      expect(this.override).toBe(topicId)
      expect(list._serverTopicRequestVersion).toBe(7)
      expect(acceptTopicChange(list, Number(topicId))).toBe(false)
      applyFormTopic(form, { topicId, readOnly: true, mainTopicId: '11' })
    },
  }
  list.popupController = { topicsController }
  resolveServerTopic(list, '42', 7)
  expect(list.listTarget.dataset.currentTopicId).toBe('42')
  expect(form).toMatchObject({ currentTopicId: '42', readOnlyTopic: true, _mainTopicId: '11' })
})

test('opening flushes the previous read before adopting All Messages', () => {
  const list = { currentTopicId: '3', suppressTopicChangeLoad: true,
    flushPendingRead() { expect(this.currentTopicId).toBe('3') } }
  expect(acceptTopicChange(list, '')).toBe(false)
  expect(list.currentTopicId).toBe('')
})
