/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { startWorkspaceTreeRequest, takeTreeRequest } from '../tree_initial_request'
import { deferOffscreenRows } from '../tree_first_paint'

const treeUrl = '/app/creatives?format=json&id=42'

describe('early workspace tree request', () => {
  const originalFetch = global.fetch
  let frame
  let nextFrame
  let navigation

  function visit(url, method = 'GET') {
    const fetchOptions = { method, signal: navigation.signal }
    startWorkspaceTreeRequest({ target: frame, detail: { url, fetchOptions } })
  }

  function render() {
    frame.dispatchEvent(new CustomEvent('turbo:before-frame-render', { detail: { newFrame: nextFrame } }))
    return nextFrame.querySelector('#creatives')
  }

  beforeEach(() => {
    global.fetch = jest.fn().mockResolvedValue({ ok: true })
    navigation = new AbortController()
    frame = document.createElement('turbo-frame')
    nextFrame = document.createElement('turbo-frame')
    nextFrame.innerHTML = '<div id="creatives"></div>'
  })

  afterEach(() => { global.fetch = originalFetch })

  test('a late boot script cannot fetch after the controller has claimed the page', async () => {
    const script = document.createElement('script')
    script.dataset.initialTreeUrl = treeUrl
    document.head.append(script)
    expect(takeTreeRequest(render(), treeUrl)).toBeUndefined()
    await import('../../creative_tree_boot')
    expect(global.fetch).not.toHaveBeenCalled()
  })

  test.each(['/app/creatives/42', '/app/creatives?id=42'])('hands off a single request for %s', async url => {
    visit(url)
    expect(global.fetch).toHaveBeenCalledWith(treeUrl, expect.objectContaining({
      headers: { Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' },
    }))
    const tree = render()
    const request = takeTreeRequest(tree, treeUrl)
    expect(await request.response).toEqual({ ok: true })
    expect(takeTreeRequest(tree, treeUrl)).toBeUndefined()
  })

  test('ignores filtered, off-site, non-GET and unrelated requests', () => {
    visit('/creatives?id=42&search=needle')
    visit('/creatives?id=1&id=42')
    visit('https://other.example/creatives?id=42')
    visit(window.location.origin + '//other.example/creatives?id=42')
    visit('/creatives?id=42', 'POST')
    visit('/creatives/42/comments')
    visit('/creatives')
    expect(global.fetch).not.toHaveBeenCalled()
  })

  test('aborts superseded and cancelled navigations before handoff', () => {
    visit('/creatives?id=1')
    visit('/app/creatives?id=42')
    expect(global.fetch.mock.calls[0][1].signal.aborted).toBe(true)
    navigation.abort()
    expect(global.fetch.mock.calls[1][1].signal.aborted).toBe(true)
    expect(takeTreeRequest(render(), treeUrl)).toBeUndefined()
  })

  test('cancels if the frame response contains no tree', () => {
    visit('/app/creatives?id=42')
    nextFrame.replaceChildren()
    render()
    expect(global.fetch.mock.calls[0][1].signal.aborted).toBe(true)
  })

  test.each([[treeUrl, true], ['/creatives?format=json&id=11', false]])('discards a page incompatible with %s (preserved %s)', (url, preserve) => {
    visit('/app/creatives?id=42')
    expect(takeTreeRequest(render(), url, preserve)).toBeUndefined()
    expect(global.fetch.mock.calls[0][1].signal.aborted).toBe(true)
  })

  test('a rejected request stays available to the normal network retry path', async () => {
    global.fetch.mockRejectedValueOnce(new TypeError('Failed to fetch'))
    visit('/app/creatives?id=42')
    await expect(takeTreeRequest(render(), treeUrl).response).rejects.toThrow('Failed to fetch')
  })
})

describe('temporary offscreen containment', () => {
  const originalIdle = window.requestIdleCallback
  let element
  let controller
  let frames

  beforeEach(() => {
    frames = []
    element = document.createElement('div')
    controller = new AbortController()
    jest.spyOn(window, 'requestAnimationFrame').mockImplementation(callback => frames.push(callback))
    window.requestIdleCallback = jest.fn()
    deferOffscreenRows(element, controller.signal)
  })

  afterEach(() => {
    controller.abort()
    jest.restoreAllMocks()
    window.requestIdleCallback = originalIdle
  })

  function paint() {
    frames.shift()()
    frames.shift()()
  }

  test('waits until the first paint and releases on idle', () => {
    paint()
    expect(element.classList.contains('tree-first-paint')).toBe(true)
    const [release, options] = window.requestIdleCallback.mock.calls[0]
    expect(options.timeout).toBe(180)
    release()
    expect(element.className).toBe('')
  })

  test('falls back to a second frame without idle callbacks', () => {
    delete window.requestIdleCallback
    paint()
    expect(element.className).toBe('')
  })

  test.each(['wheel', 'keydown', 'touchstart', 'pointerdown', 'turbo:before-visit', 'abort'])('releases on %s before paint', type => {
    if (type === 'abort') controller.abort()
    else document.dispatchEvent(new Event(type))
    expect(element.className).toBe('')
    paint()
    expect(window.requestIdleCallback).not.toHaveBeenCalled()
  })
})
