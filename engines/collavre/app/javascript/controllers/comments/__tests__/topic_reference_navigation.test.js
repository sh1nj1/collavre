import { jest } from '@jest/globals'
import { followTopicReference } from '../topic_reference_navigation'

function controllerDouble() {
  return {
    creativeId: 5,
    flushPendingRead: jest.fn(),
    resetToLatest: jest.fn(),
    switchToTopic: jest.fn(),
  }
}

function linkIn(html) {
  document.body.innerHTML = html
  return document.querySelector('a')
}

describe('followTopicReference', () => {
  test('opens the message a topic link names, around it in its own topic', () => {
    const controller = controllerDouble()
    const event = { preventDefault: jest.fn() }
    const link = linkIn('<a href="#" class="comment-topic-switch" data-topic-id="3" data-comment-id="42">x</a>')

    expect(followTopicReference(controller, event, link)).toBe(true)

    expect(event.preventDefault).toHaveBeenCalled()
    expect(controller.flushPendingRead).toHaveBeenCalled()
    expect(controller.highlightAfterLoad).toBe('42')
    expect(controller.highlightCreativeId).toBe('5')
    expect(controller.resetToLatest).toHaveBeenCalled()
    expect(controller.switchToTopic).not.toHaveBeenCalled()
  })

  test('opens the message even before the chat knows its creative', () => {
    const controller = { ...controllerDouble(), creativeId: null }
    const link = linkIn('<a href="#" class="comment-topic-switch" data-topic-id="3" data-comment-id="42">x</a>')

    followTopicReference(controller, { preventDefault: jest.fn() }, link)

    expect(controller.highlightCreativeId).toBe('')
  })

  test('switches to the topic when the link names no message', () => {
    const controller = controllerDouble()
    const link = linkIn('<a href="#" class="comment-topic-switch" data-topic-id="3">x</a>')

    expect(followTopicReference(controller, { preventDefault: jest.fn() }, link)).toBe(true)

    expect(controller.switchToTopic).toHaveBeenCalledWith('3')
    expect(controller.resetToLatest).not.toHaveBeenCalled()
  })

  test('leaves other clicks alone', () => {
    const controller = controllerDouble()
    document.body.innerHTML = '<span>x</span>'

    expect(followTopicReference(controller, { preventDefault: jest.fn() }, document.querySelector('span'))).toBe(false)
  })
})
