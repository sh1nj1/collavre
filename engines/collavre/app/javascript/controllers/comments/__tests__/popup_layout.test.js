/** @jest-environment jsdom */
import PopupController from '../popup_controller'
import { jest } from '@jest/globals'
import * as layout from '../popup_layout'

let host
beforeEach(() => {
  host = {
    __proto__: PopupController.prototype,
    application: { getControllerForElementAndIdentifier: () => null },
    element: document.createElement('div'),
    isDocked: () => false, isMobile: () => false, isFullscreen: () => false,
    syncDockedUI: jest.fn(), close: jest.fn(),
  }
  host.handleResizeMove = host.handleResizeMove.bind(host)
  host.handleResizeStop = host.handleResizeStop.bind(host)
})
afterEach(() => {
  localStorage.removeItem(layout.SIZE_STORAGE_KEY)
  delete navigator.wakeLock
  jest.restoreAllMocks()
})

test('an anchor at the bottom right leaves the popup inside the viewport', () => {
  const { innerHeight, innerWidth } = window
  host.currentButton = { getBoundingClientRect: () => ({ bottom: innerHeight, right: innerWidth }) }
  Object.defineProperty(host.element, 'offsetHeight', { value: 280 })
  host.updatePosition()
  expect(host.element.style.top).toBe((innerHeight - 284) + 'px')
  expect(host.element.style.right).toBe('24px')
})

test.each(['right', 'left'])('dragging the %s handle persists the minimum size and releases listeners', direction => {
  host.element.getBoundingClientRect = () => ({ left: 0, top: 0, width: 350, height: 400 })
  host.startResize(new MouseEvent('mousedown'), direction)
  window.dispatchEvent(new MouseEvent('mousemove', { clientX: direction === 'left' ? 300 : -300, clientY: 350 }))
  window.dispatchEvent(new MouseEvent('mouseup'))
  expect(host.resizing).toBeNull()
  expect(JSON.parse(localStorage.getItem(layout.SIZE_STORAGE_KEY))).toEqual({ width: '200px', height: '200px' })
  expect(host.element.style.left).toBe(direction === 'left' ? '150px' : '0px')
})

test('leaving docked mode closes the panel and native touch clicks are suppressed', () => {
  host.element.classList.add('docked', 'docked-collapsed')
  host.handleDockedMediaChange({ matches: false })
  expect(host.element.className).toBe('')
  expect(host.syncDockedUI).toHaveBeenCalled()
  const event = { preventDefault: jest.fn() }
  host.handleCloseButtonTouchStart(event)
  host.handleCloseButtonTouchEnd(event)
  expect(event.preventDefault).toHaveBeenCalledTimes(2)
  expect(host.close).toHaveBeenCalledTimes(2)
})

test('a late wake lock is released when the popup closes', async () => {
  const sentinel = { release: jest.fn() }
  navigator.wakeLock = { request: jest.fn().mockResolvedValue(sentinel) }
  host.element.style.display = 'flex'
  const pending = host._requestWakeLock()
  host.element.style.display = 'none'
  await pending
  expect(sentinel.release).toHaveBeenCalledTimes(1)
  expect(host._wakeLockRequest).toBeNull()
})

test('a browser release clears the lock and a rejected reacquisition can be retried', async () => {
  const sentinel = new EventTarget()
  const log = jest.spyOn(console, 'debug').mockImplementation(() => {})
  navigator.wakeLock = { request: jest.fn().mockResolvedValueOnce(sentinel).mockRejectedValueOnce(new Error('low battery')).mockRejectedValueOnce('unavailable') }
  host.element.style.display = 'flex'
  await host._requestWakeLock()
  expect(host._wakeLock).toBe(sentinel)
  sentinel.dispatchEvent(new Event('release'))
  expect(host._wakeLock).toBeNull()
  await host._requestWakeLock()
  await host._requestWakeLock()
  expect(host._wakeLockRequest).toBeNull()
  expect(log).toHaveBeenCalledTimes(2)
})

test('clearing a docked chat cancels pending opens and hides editor overlap in fullscreen', () => {
  const open = jest.fn()
  jest.useFakeTimers()
  try {
    Object.assign(host, {
      openGeneration: 0, titleTarget: document.createElement('span'),
      dockedOpenTimeout: setTimeout(open, 100), closeChildControllers: jest.fn(),
      _hideNavDropdown: jest.fn(), dispatchPopupClosed: jest.fn(), showPopup: jest.fn(),
    })
    host.resetDockedToEmpty()
    jest.advanceTimersByTime(150)
    expect(open).not.toHaveBeenCalled()
    expect(host.dockedOpenTimeout).toBeNull()
    host.element.style.display = 'flex'
    host.isFullscreen = () => true
    host.handleEditingStart()
    expect(host.element.classList.contains('editor-behind')).toBe(false)
    host.isFullscreen = () => false
    host.handleEditingStart()
    expect(host.element.classList.contains('editor-behind')).toBe(true)
  } finally {
    jest.useRealTimers()
  }
})
