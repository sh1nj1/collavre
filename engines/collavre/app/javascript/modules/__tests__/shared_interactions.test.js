/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import CommandArgsForm from '../command_args_form'
import { ResizePointer } from '../../lib/resize_pointer'
import { appendMentionAvatar } from '../mention_avatar'
import { createLoadMoreIndicator } from '../../creatives/tree_pagination'

afterEach(() => document.body.replaceChildren())

test('Escape leaves the underlying command form alone until it is on top', () => {
  const onCancel = jest.fn()
  const form = new CommandArgsForm({ onCancel })
  form.show({ name: 'test', input_schema: [{ name: 'name', type: 'string' }] })
  const upper = document.createElement('div')
  upper.className = 'modal-dialog open'
  document.body.append(upper)
  const escape = () => document.dispatchEvent(new KeyboardEvent('keydown', {
    key: 'Escape', cancelable: true, bubbles: true
  }))
  escape()
  expect(onCancel).not.toHaveBeenCalled()
  upper.remove()
  escape()
  expect(onCancel).toHaveBeenCalledTimes(1)
})

test('a second pointer cannot take over and lost capture is safe to release', () => {
  const handle = { setPointerCapture: jest.fn(), hasPointerCapture: () => false, releasePointerCapture: jest.fn() }
  const pointer = new ResizePointer(handle)
  const down = { button: 0, pointerId: 3, preventDefault: jest.fn() }
  expect(pointer.start(down)).toBe(true)
  expect(pointer.start({ ...down, pointerId: 4 })).toBe(false)
  expect(pointer.id).toBe(3)
  pointer.release()
  expect(handle.releasePointerCapture).not.toHaveBeenCalled()
  expect(pointer.id).toBeNull()
})

test('mentions without an image use the adjacent name alone', () => {
  const item = document.createElement('li')
  appendMentionAvatar(item, {})
  expect(item.children).toHaveLength(0)
  appendMentionAvatar(item, { avatar_url: '/avatar.png' })
  expect(item.querySelector('img[width="20"][height="20"][alt=""]')).toBeTruthy()
})

test('load more keeps its placement class and decorative dots', () => {
  const indicator = createLoadMoreIndicator()
  expect(indicator.matches('.creative-chats-load-more[role=status][aria-live=polite]')).toBe(true)
  expect(indicator.querySelectorAll('[aria-hidden=true] .creative-loading-dot')).toHaveLength(3)
})

test('the command menu renders the avatar alongside a literal name', () => {
  const form = new CommandArgsForm()
  const menu = document.createElement('ul')
  form._renderMentionDropdown(menu, document.createElement('input'), [
    { name: '<Alex>', avatar_url: '/alex.png' }, { name: 'Sam' }
  ])
  expect(menu.querySelectorAll('img')).toHaveLength(1)
  expect(menu.querySelector('img').getAttribute('src')).toBe('/alex.png')
  expect(menu.textContent).toBe('<Alex>Sam')
})
