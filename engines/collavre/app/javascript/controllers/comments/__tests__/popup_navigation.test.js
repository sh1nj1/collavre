/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import history from '../../../lib/chat_history'
import PopupController from '../popup_controller'

let host, menu, back

beforeEach(() => {
  jest.useFakeTimers()
  menu = document.createElement('div')
  back = document.createElement('button')
  document.body.append(menu, back)
  host = {
    __proto__: PopupController.prototype,
    element: document.createElement('div'),
    hasNavBackTarget: true, navBackTarget: back,
    hasNavContainerTarget: true, navContainerTarget: menu,
    hasNavDropdownTarget: true, navDropdownTarget: menu,
    open: jest.fn(), openForCreative: jest.fn(), _navigateToEntry: jest.fn(),
  }
  host.handleDropdownOutsideClick = host.handleDropdownOutsideClick.bind(host)
  history.clear()
  history.push({ creativeId: 1, snippet: '<b>First</b>' })
  history.push({ creativeId: 2, snippet: 'Second' })
})

afterEach(() => {
  host._hideNavDropdown()
  history.clear()
  document.body.replaceChildren()
  jest.restoreAllMocks()
  jest.useRealTimers()
})

test('back and forward select entries and disable the button once only one remains', () => {
  host.navigateBack()
  expect(host._navigateToEntry).toHaveBeenCalledWith(expect.objectContaining({ creativeId: '1' }), 'back')
  host.navigateForward()
  expect(host._navigateToEntry).toHaveBeenCalledWith(expect.objectContaining({ creativeId: '2' }), 'forward')
  history.remove('1')
  host._updateNavButtons()
  expect(back.disabled).toBe(true)
  host.navigateBack()
  host.navigateForward()
  expect(host._navigateToEntry).toHaveBeenCalledTimes(2)
})

test('recent chats use plain text and support selection, removal and closing outside', () => {
  history.push({ creativeId: 3 })
  host.element.dataset.removeFromHistoryLabel = 'Remove'
  host.showRecentChats(new Event('contextmenu'))
  jest.advanceTimersByTime(20)
  expect(menu.querySelector('b')).toBeNull()
  expect(menu.querySelector('.chat-nav-dropdown-label').textContent).toBe('<b>First</b>')
  expect(menu.querySelector('.chat-nav-dropdown-remove').title).toBe('Remove')
  menu.querySelector('.chat-nav-dropdown-remove').click()
  expect(history.recentList()).toHaveLength(2)
  expect(menu.querySelector('.chat-nav-dropdown-label').textContent).toBe('Second')
  menu.querySelector('.chat-nav-dropdown-label').click()
  expect(host._navigateToEntry).toHaveBeenCalledWith(expect.objectContaining({ creativeId: '2' }))
  expect(menu.style.display).toBe('none')
  host.showRecentChats(new Event('contextmenu'))
  jest.advanceTimersByTime(20)
  document.body.click()
  expect(menu.childElementCount).toBe(0)
  host.showRecentChats(new Event('contextmenu'))
  menu.querySelector('.chat-nav-dropdown-remove').click()
  expect(menu.style.display).toBe('none')
  expect(back.disabled).toBe(true)
})

test.each([['mousedown', 'mouseup', 'mouseleave'], ['touchstart', 'touchend', 'touchcancel']])(
  'long press via %s consumes exactly one back click', (start, end, cancel) => {
    host._setupNavLongPress()
    back.dispatchEvent(new Event(start))
    back.dispatchEvent(new Event(cancel))
    jest.advanceTimersByTime(500)
    expect(menu.childElementCount).toBe(0)
    back.dispatchEvent(new Event(start))
    jest.advanceTimersByTime(500)
    back.dispatchEvent(new Event(end))
    expect(menu.style.display).toBe('block')
    host.navigateBack()
    expect(host._navigateToEntry).not.toHaveBeenCalled()
    host.navigateBack()
    expect(host._navigateToEntry).toHaveBeenCalledTimes(1)
  }
)

test('opens a visible tree row or falls back to the stored creative and permissions', async () => {
  document.body.innerHTML = '<creative-tree-row creative-id="1"><button name="show-comments-btn"></button></creative-tree-row>'
  await PopupController.prototype._navigateToEntry.call(host, { creativeId: '1' })
  expect(host.open).toHaveBeenCalledWith(document.querySelector('button'), { creativeId: '1' })
  await PopupController.prototype._navigateToEntry.call(host, { creativeId: '9', canComment: true, snippet: 'Other' })
  expect(host.openForCreative).toHaveBeenCalledTimes(1)
  expect(host.element.dataset).toMatchObject({ creativeId: '9', canComment: 'true', creativeSnippet: 'Other' })
  expect(host._isNavigating).toBe(false)
})

test.each(['back', 'forward'])('skips a stale chat when moving %s', async direction => {
  jest.spyOn(console, 'warn').mockImplementation(() => {})
  history.push({ creativeId: 3 })
  host.openForCreative.mockRejectedValueOnce(new Error('gone'))
  await PopupController.prototype._navigateToEntry.call(host, { creativeId: '2' }, direction)
  expect(history.recentList().map(entry => entry.creativeId)).toEqual(['1', '3'])
  expect(host._navigateToEntry).toHaveBeenCalledWith(expect.any(Object), direction)
  expect(host._isNavigating).toBe(false)
})

test('returns to Inbox Main from an All items history entry', async () => {
  host.element.setAttribute('data-comments--attention-inbox-id-value', '8')
  host.element.dataset.inboxMainId = '9'
  await PopupController.prototype._navigateToEntry.call(host, { creativeId: '8', allItems: true })
  expect(host.open).toHaveBeenCalledWith(null, { creativeId: '8', topicId: '9', allItems: true })
  expect(host.openForCreative).not.toHaveBeenCalled()
})
