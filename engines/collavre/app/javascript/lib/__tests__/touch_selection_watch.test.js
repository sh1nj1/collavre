/**
 * @jest-environment jsdom
 */

import { jest } from '@jest/globals'
import { SETTLE_MS, watchTouchSelection } from '../touch_selection_watch'

function pointerDown(pointerType) {
  const event = new Event('pointerdown', { bubbles: true })
  if (pointerType !== undefined) event.pointerType = pointerType
  document.body.dispatchEvent(event)
}

function changeSelection() {
  document.dispatchEvent(new Event('selectionchange'))
}

function selectText() {
  const range = document.createRange()
  range.selectNodeContents(document.querySelector('p'))
  window.getSelection().removeAllRanges()
  window.getSelection().addRange(range)
}

describe('watchTouchSelection', () => {
  let stops

  function watch(callback) {
    const stop = watchTouchSelection(callback)
    stops.push(stop)
    return stop
  }

  beforeEach(() => {
    jest.useFakeTimers()
    document.body.innerHTML = '<p>Some message text</p>'
    stops = []
  })

  afterEach(() => {
    jest.restoreAllMocks()
    stops.forEach(stop => stop())
    window.getSelection().removeAllRanges()
    jest.useRealTimers()
  })

  test('reports a touch selection once it has settled', () => {
    const callback = jest.fn()
    watch(callback)
    pointerDown('touch')
    selectText()

    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS - 1)
    // Still moving: the wait starts over.
    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS - 1)
    expect(callback).not.toHaveBeenCalled()

    jest.advanceTimersByTime(1)
    expect(callback).toHaveBeenCalledTimes(1)
    expect(callback).toHaveBeenCalledWith(window.getSelection())
  })

  test('leaves mouse selections to mouseup', () => {
    const callback = jest.fn()
    watch(callback)
    selectText()

    // No pointer seen yet counts as a mouse.
    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS)
    pointerDown('mouse')
    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS)
    // A pointerdown without a type (synthesized) counts as a mouse too.
    pointerDown('touch')
    pointerDown()
    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS)

    expect(callback).not.toHaveBeenCalled()
  })

  test('reports pen selections', () => {
    const callback = jest.fn()
    watch(callback)
    pointerDown('pen')
    selectText()
    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS)

    expect(callback).toHaveBeenCalledTimes(1)
  })

  test('does not report a cleared or missing selection', () => {
    const callback = jest.fn()
    watch(callback)
    pointerDown('touch')

    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS)

    jest.spyOn(window, 'getSelection').mockReturnValue(null)
    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS)

    expect(callback).not.toHaveBeenCalled()
  })

  test('shares one document listener between subscribers', () => {
    const add = jest.spyOn(document, 'addEventListener')
    const remove = jest.spyOn(document, 'removeEventListener')
    const first = jest.fn()
    const second = jest.fn()
    const stopFirst = watch(first)
    watch(second)

    expect(add.mock.calls.filter(([type]) => type === 'selectionchange')).toHaveLength(1)

    pointerDown('touch')
    selectText()
    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS)
    expect(first).toHaveBeenCalledTimes(1)
    expect(second).toHaveBeenCalledTimes(1)

    stopFirst()
    expect(remove.mock.calls.filter(([type]) => type === 'selectionchange')).toHaveLength(0)
    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS)
    expect(first).toHaveBeenCalledTimes(1)
    expect(second).toHaveBeenCalledTimes(2)
  })

  test('stops listening, and drops a pending report, with the last subscriber', () => {
    const remove = jest.spyOn(document, 'removeEventListener')
    const callback = jest.fn()
    const stop = watch(callback)
    pointerDown('touch')
    selectText()
    changeSelection()

    stop()
    jest.advanceTimersByTime(SETTLE_MS)
    expect(callback).not.toHaveBeenCalled()
    expect(remove.mock.calls.map(([type]) => type)).toEqual(['selectionchange', 'pointerdown'])

    // A later watcher starts from a mouse again, not the touch seen before.
    const later = jest.fn()
    watch(later)
    changeSelection()
    jest.advanceTimersByTime(SETTLE_MS)
    expect(later).not.toHaveBeenCalled()
  })
})
