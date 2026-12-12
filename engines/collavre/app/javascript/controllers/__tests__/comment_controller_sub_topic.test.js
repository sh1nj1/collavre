/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import CommentController from '../comment_controller'

afterEach(() => {
  document.body.innerHTML = ''
  window.getSelection().removeAllRanges()
  jest.restoreAllMocks()
})

function build({ inPopup = true } = {}) {
  const item = `<div class="comment-item" data-comment-id="9">
      <div class="comment-content"><p>First item</p><p id="second">Second item</p></div>
    </div>`
  document.body.innerHTML = inPopup ? `<div id="comments-popup">${item}</div>` : item
  const element = document.querySelector('.comment-item')
  const topics = { startSubTopic: jest.fn() }
  const controller = Object.create(CommentController.prototype)
  Object.defineProperties(controller, {
    element: { value: element },
    application: { value: { getControllerForElementAndIdentifier: jest.fn(() => topics) } },
  })
  return { controller, topics, event: { preventDefault: jest.fn() } }
}

test('starts a sub-topic for the whole message when nothing is selected', () => {
  const { controller, topics, event } = build()

  controller.startSubTopic(event)

  expect(event.preventDefault).toHaveBeenCalled()
  expect(controller.application.getControllerForElementAndIdentifier)
    .toHaveBeenCalledWith(document.getElementById('comments-popup'), 'comments--topics')
  expect(topics.startSubTopic).toHaveBeenCalledWith('9', null)
})

test('narrows the sub-topic to the selected passage and clears the selection', () => {
  const { controller, topics, event } = build()
  const range = document.createRange()
  range.selectNodeContents(document.getElementById('second'))
  window.getSelection().addRange(range)

  controller.startSubTopic(event)

  expect(topics.startSubTopic).toHaveBeenCalledWith('9', 'Second item')
  expect(window.getSelection().rangeCount).toBe(0)
})

test('does nothing outside the chat popup', () => {
  const { controller, topics, event } = build({ inPopup: false })

  controller.startSubTopic(event)

  expect(topics.startSubTopic).not.toHaveBeenCalled()
})
