/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import history from '../../../lib/chat_history'
import { handleCreativeChatClick, openAllItems } from '../creative_chat_navigation'
import { open, resetDockedToEmpty } from '../popup_opening'

let popup
const main = { creativeId: '8', topicId: '9', allItems: true }

beforeEach(() => {
  history.clear()
  const element = document.createElement('div')
  element.setAttribute('data-comments--attention-inbox-id-value', '8')
  Object.assign(element.dataset, { inboxMainId: '9', allItemsTitle: 'All items' })
  popup = {
    element, titleTarget: document.createElement('h3'), openGeneration: 0,
    application: { getControllerForElementAndIdentifier: () => null },
    isDocked: () => true, isFullscreen: () => false,
    open: jest.fn(), expandDocked: jest.fn(), prepareSize: jest.fn(), showPopup: jest.fn(), updatePosition: jest.fn(),
    notifyChildControllers: jest.fn().mockResolvedValue(true), _updateNavButtons: jest.fn(), dispatchPopupOpened: jest.fn(),
  }
})
afterEach(() => history.clear())

function button(data = {}) {
  const element = document.createElement('button')
  Object.assign(element.dataset, data)
  return element
}

test('the All items button expands the dock and opens Inbox Main', () => {
  const trigger = button({ allItemsChat: 'true' })
  handleCreativeChatClick(popup, { button: trigger })
  expect(popup.expandDocked).toHaveBeenCalledTimes(1)
  expect(popup.open).toHaveBeenCalledWith(trigger, main)
})

test('the Inbox menu reopens the Inbox instead of treating All items as current', () => {
  const trigger = button({ creativeId: '8' })
  popup.element.style.display = 'flex'
  popup.element.dataset.creativeId = '8'
  popup.element.setAttribute('data-all-items', '')
  handleCreativeChatClick(popup, { button: trigger, creativeId: '8' })
  expect(popup.open).toHaveBeenCalledWith(trigger, { creativeId: '8' })
})

test('nothing opens without an inbox or its Main topic', () => {
  delete popup.element.dataset.inboxMainId
  expect(openAllItems(popup)).toBe(false)
  popup.element.dataset.inboxMainId = '9'
  popup.element.removeAttribute('data-comments--attention-inbox-id-value')
  expect(openAllItems(popup)).toBe(false)
  expect(popup.open).not.toHaveBeenCalled()
})

test('losing the open creative falls back to Inbox Main', () => {
  popup.open.mockReturnValue(Promise.resolve())
  popup.element.dataset.creativeId = '3'
  resetDockedToEmpty(popup)
  expect(popup.open).toHaveBeenCalledWith(null, main)
  expect(popup.element.dataset.creativeId).toBe('3')
})

test('opening marks All items, keeps focus where it was and a regular chat clears it', async () => {
  await open(popup, null, main)
  expect(popup.element.hasAttribute('data-all-items')).toBe(true)
  expect(popup.element.dataset).toMatchObject({ creativeId: '8', canComment: 'true', autoFocusOnOpen: 'false' })
  expect(popup.titleTarget.textContent).toBe('All items')
  expect(history.current()).toMatchObject({ creativeId: '8', allItems: true })

  await open(popup, button({ allItemsChat: 'true' }), main)
  expect(popup.element.dataset.autoFocusOnOpen).toBe('true')

  await open(popup, button({ creativeId: '8', creativeSnippet: 'Inbox', canComment: 'true', autoFocusOnOpen: 'false' }))
  expect(popup.element.hasAttribute('data-all-items')).toBe(false)
  expect(popup.element.dataset.autoFocusOnOpen).toBe('false')
  expect(popup.titleTarget.textContent).toBe('Inbox')
  expect(history.recentList()).toHaveLength(1)
  expect(history.current().allItems).toBeUndefined()

  await open(popup, null, main)
  expect(history.current().allItems).toBe(true)
})
