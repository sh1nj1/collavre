/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import WebauthnController from '../webauthn_controller'

const CHROME = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36'

test.each([
  ['Edge on Windows', `${CHROME} Edg/140.0.0.0`],
  ['Chrome on Windows', CHROME],
  ['Safari on macOS', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15'],
])('names a new passkey "%s"', (name, userAgent) => {
  const agent = jest.spyOn(navigator, 'userAgent', 'get').mockReturnValue(userAgent)
  expect(WebauthnController.prototype.generateDefaultNickname()).toBe(name)
  agent.mockRestore()
})
