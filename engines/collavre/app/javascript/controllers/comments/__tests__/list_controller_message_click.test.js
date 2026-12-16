/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import ListController from '../list_controller'

let controller

beforeEach(() => {
  document.body.innerHTML = '<div id="messages"></div>'
  const list = document.querySelector('#messages')
  for (const id of ['7', '9', '11', '13']) {
    list.insertAdjacentHTML('beforeend', `
<div class="comment-item" id="comment_${id}">
  <input type="checkbox" class="comment-select-checkbox" value="${id}">
  <div class="comment-byline">
    <button type="button">Avatar</button>
    <div role="menu"><em>Profile</em></div>
    <strong>Author</strong>
    <a href="#link">Link</a>
    <img alt="Reader">
  </div>
  <div class="comment-content">
    <p>Message</p>
    <div contenteditable="true">Editing</div>
  </div>
</div>
    `)
  }

  controller = Object.create(ListController.prototype)
  Object.defineProperty(controller, 'listTarget', { value: list })
  controller.selection = new Set()
  controller.notifySelectionChange = jest.fn()
  controller.updateSelectionActionBar = jest.fn()
  list.addEventListener('click', event => controller.handleClick(event))
  list.addEventListener('change', event => controller.handleChange(event))
})

afterEach(() => {
  window.getSelection().removeAllRanges()
  document.body.innerHTML = ''
})

function clickTitleBar(message, detail = 1) {
  message.querySelector('strong').dispatchEvent(new MouseEvent('click', { bubbles: true, detail }))
}

test('title bar clicks toggle immediately and stay in sync with checkboxes', () => {
  const first = document.querySelector('#comment_7')
  const second = document.querySelector('#comment_9')
  clickTitleBar(first)
  expect([...controller.selection]).toEqual(['7'])
  clickTitleBar(second)
  expect([...controller.selection]).toEqual(['7', '9'])

  expect(first.querySelector('input').checked).toBe(true)
  expect(first.classList.contains('selected-for-move')).toBe(true)
  expect(first.draggable).toBe(true)

  clickTitleBar(first, 2)
  expect([...controller.selection]).toEqual(['9'])
  expect(first.querySelector('input').checked).toBe(false)
  expect(first.draggable).toBe(false)
  document.querySelector('#comment_9 input').click()
  expect(controller.selection.size).toBe(0)
  expect(controller.updateSelectionActionBar).toHaveBeenCalledTimes(4)
})

test.each(['a', 'button', 'img', '[role="menu"] em'])('clicking %s in the title bar leaves selection alone', selector => {
  document.querySelector(`.comment-byline ${selector}`).click()
  expect(controller.selection.size).toBe(0)
})

test.each(['.comment-content', '.comment-content p', '[contenteditable]'])('clicking %s in the body leaves selection alone', selector => {
  document.querySelector(selector).click()
  expect(controller.selection.size).toBe(0)
})

test('selecting text in the body leaves message selection alone', () => {
  const first = document.querySelector('#comment_7 p')
  const last = document.querySelector('#comment_11 p')
  window.getSelection().setBaseAndExtent(first.firstChild, 3, last.firstChild, 3)
  for (const type of ['mousedown', 'mouseup', 'click']) {
    last.dispatchEvent(new MouseEvent(type, { bubbles: true }))
  }
  expect(controller.selection.size).toBe(0)
})

test('dragging to select title bar text leaves message selection alone', () => {
  const text = document.querySelector('strong')
  window.getSelection().selectAllChildren(text)
  text.click()
  expect(controller.selection.size).toBe(0)
})

test('a handled click or a title bar outside a message leaves selection alone', () => {
  const text = document.querySelector('strong')
  text.addEventListener('click', event => event.preventDefault())
  text.click()
  document.querySelector('.comment-item').click()
  document.querySelector('input').remove()
  text.parentElement.click()
  expect(controller.selection.size).toBe(0)
})

test('checkbox selection synchronizes even if the row is absent', () => {
  const checkbox = document.querySelector('input')
  controller.listTarget.append(checkbox)
  checkbox.click()
  expect([...controller.selection]).toEqual(['7'])
})
