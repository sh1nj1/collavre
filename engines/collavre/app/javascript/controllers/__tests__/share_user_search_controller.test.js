import { jest } from '@jest/globals'
import ShareUserSearchController from '../share_user_search_controller'

describe('share user search keyboard delegation', () => {
  test.each(['ArrowDown', 'ArrowUp', 'Enter'])('delegates %s to popup', key => {
    const controller = Object.create(ShareUserSearchController.prototype)
    controller.popup = { handleKey: jest.fn().mockReturnValue(true) }
    const event = { key }
    controller.handleKey(event)
    expect(controller.popup.handleKey).toHaveBeenCalledWith(event)
  })

  test('handles absent popup', () => {
    const controller = Object.create(ShareUserSearchController.prototype)
    expect(() => controller.handleKey({ key: 'Enter' })).not.toThrow()
  })
})

describe('share user search requests', () => {
  const originalFetch = global.fetch
  let controller, answers

  beforeEach(() => {
    jest.useFakeTimers()
    answers = []
    global.fetch = jest.fn(() => new Promise(resolve => { answers.push(users => resolve({ ok: true, json: async () => users })) }))
    controller = Object.create(ShareUserSearchController.prototype)
    const input = document.createElement('input')
    Object.defineProperties(controller, {
      inputTarget: { value: input }, element: { value: document.createElement('div') },
      scopeValue: { value: '' }, creativeIdValue: { value: '' },
    })
    controller.popup = { hide: jest.fn(), setItems: jest.fn(), showAt: jest.fn() }
  })

  afterEach(() => {
    jest.useRealTimers()
    global.fetch = originalFetch
  })

  const type = value => { controller.inputTarget.value = value; controller.input() }

  test('clearing the field or leaving the page cancels the pending search', () => {
    type('a')
    type('')
    jest.advanceTimersByTime(300)
    type('a')
    controller.disconnect()
    jest.advanceTimersByTime(300)
    expect(fetch).not.toHaveBeenCalled()
  })

  test('an answer to an older query is dropped', async () => {
    type('a')
    jest.advanceTimersByTime(300)
    type('ab')
    jest.advanceTimersByTime(300)
    answers[1]([{ email: 'ab@example.com' }])
    await jest.advanceTimersByTimeAsync(0)
    answers[0]([{ email: 'a@example.com' }])
    await jest.advanceTimersByTimeAsync(0)
    expect(controller.popup.setItems.mock.calls.map(([items]) => items.map(item => item.value))).toEqual([['ab@example.com']])
  })
})
