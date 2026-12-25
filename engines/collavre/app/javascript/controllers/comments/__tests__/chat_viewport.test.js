/**
 * @jest-environment jsdom
 */
import { clearKeyboardFit, dockedMediaQuery, fitToKeyboard, isMobileChat, needsKeyboardFit } from '../chat_viewport'

const original = {
  innerWidth: window.innerWidth,
  innerHeight: window.innerHeight,
  matchMedia: window.matchMedia,
  visualViewport: window.visualViewport,
}

function setWindow(values) {
  Object.entries(values).forEach(([key, value]) => {
    Object.defineProperty(window, key, { value, configurable: true, writable: true })
  })
}

afterEach(() => setWindow(original))

test.each([
  [390, 844, true],
  [600, 900, true],
  [750, 315, false],
  [960, 500, false],
  [961, 500, false],
  [768, 1024, false],
])('isMobileChat at %ix%i is %s', (innerWidth, innerHeight, expected) => {
  setWindow({ innerWidth, innerHeight })
  expect(isMobileChat()).toBe(expected)
})

test.each([
  [390, 844, true],
  [960, 500, true],
  [961, 500, false],
  [844, 501, false],
])('keyboard fitting at %ix%i is %s', (innerWidth, innerHeight, expected) => {
  setWindow({ innerWidth, innerHeight })
  expect(needsKeyboardFit()).toBe(expected)
})

test('dockedMediaQuery uses matchMedia when available', () => {
  const query = { matches: true }
  setWindow({ matchMedia: media => media === '(min-width: 768px)' ? query : null })
  expect(dockedMediaQuery()).toBe(query)
})

test.each([[767, false], [768, true]])('dockedMediaQuery falls back to width %i', (innerWidth, matches) => {
  setWindow({ matchMedia: undefined, innerWidth })
  const query = dockedMediaQuery()
  expect(query.matches).toBe(matches)
  expect(() => { query.addEventListener(); query.removeEventListener() }).not.toThrow()
})

test('fits the chat above the keyboard and clears it', () => {
  const element = document.createElement('div')
  setWindow({ innerHeight: 390, visualViewport: { height: 200, offsetTop: 10 } })
  fitToKeyboard(element)
  expect(element.style.getPropertyValue('--chat-visible-height')).toBe('200px')
  expect(element.style.getPropertyValue('--chat-visible-top')).toBe('10px')
  expect(element.style.bottom).toBe('180px')
  expect(element.style.maxHeight).toBe('210px')

  clearKeyboardFit(element)
  expect(element.style.getPropertyValue('--chat-visible-height')).toBe('')
  expect(element.style.getPropertyValue('--chat-visible-top')).toBe('')
  expect(element.style.bottom).toBe('')
})

test.each([[{ height: 400, offsetTop: 0 }], [undefined]])('uses no inset without a keyboard (%p)', visualViewport => {
  const element = document.createElement('div')
  setWindow({ innerHeight: 390, visualViewport })
  fitToKeyboard(element)
  expect(element.style.bottom).toBe('0px')
  expect(element.style.maxHeight).toBe('')
})
