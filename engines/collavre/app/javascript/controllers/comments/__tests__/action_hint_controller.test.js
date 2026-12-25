/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'
import { Application } from '@hotwired/stimulus'
import ActionHintController from '../action_hint_controller'

let application
let labelRects

const button = (id) => document.getElementById(id)

beforeEach(async () => {
  document.body.innerHTML = `
    <div id="bar" data-controller="comments--action-hint" data-action="click->comments--action-hint#show:capture">
      <button id="image" class="composer-action" title="Image"><svg></svg><span class="composer-action-label">Image</span></button>
      <button id="search" class="composer-action" title="Search"><svg></svg><span class="composer-action-label">Search</span></button>
      <button id="other">Other</button>
    </div>`
  labelRects = []
  document.querySelectorAll('.composer-action-label').forEach((label) => { label.getClientRects = () => labelRects })
  application = Application.start()
  application.register('comments--action-hint', ActionHintController)
  await Promise.resolve()
  jest.useFakeTimers()
})

afterEach(() => {
  jest.useRealTimers()
  application.stop()
})

test('an icon-only action shows its title briefly', () => {
  button('image').click()
  expect(button('image').dataset.hint).toBe('Image')
  jest.advanceTimersByTime(1500)
  expect(button('image').dataset.hint).toBeUndefined()
})

test('tapping another action moves the hint and restarts its timer', () => {
  button('image').click()
  jest.advanceTimersByTime(1000)
  button('search').click()
  expect(button('image').dataset.hint).toBeUndefined()
  jest.advanceTimersByTime(1000)
  expect(button('search').dataset.hint).toBe('Search')
})

test('no hint appears when the label is visible or the target is not an action', () => {
  button('other').click()
  labelRects = [{}]
  button('image').click()
  expect(document.querySelector('[data-hint]')).toBeNull()
})

test('disconnecting clears the hint', () => {
  button('image').click()
  application.getControllerForElementAndIdentifier(button('bar'), 'comments--action-hint').disconnect()
  expect(button('image').dataset.hint).toBeUndefined()
})
