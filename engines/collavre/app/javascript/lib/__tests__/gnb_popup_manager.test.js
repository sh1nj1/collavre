/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { notifyPopupOpen, onOtherPopupOpen } from '../gnb_popup_manager'

test('only another popup closes a registered panel, until disposal', () => {
  const close = jest.fn()
  const dispose = onOtherPopupOpen('menu', close)
  notifyPopupOpen('menu')
  document.dispatchEvent(new Event('gnb:popup-open'))
  expect(close).not.toHaveBeenCalled()
  notifyPopupOpen('search')
  expect(close).toHaveBeenCalledTimes(1)
  dispose()
  notifyPopupOpen('search')
  expect(close).toHaveBeenCalledTimes(1)
})
