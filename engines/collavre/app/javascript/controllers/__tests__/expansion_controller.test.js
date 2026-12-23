/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import ExpansionController from '../creatives/expansion_controller'
import { reserveExpansionIntent } from '../../lib/api/expansion_intent'

const flush = () => new Promise((resolve) => setTimeout(resolve, 0))

describe('creative expansion persistence', () => {
  let controller
  let row
  let children
  let toggleFetch
  let fenceSequence = 0
  beforeEach(() => {
    document.body.innerHTML = '<section><creative-tree-row creative-id="1"></creative-tree-row><div id="creative-children-1" data-loaded="true"><creative-tree-row creative-id="2"></creative-tree-row></div></section>'
    controller = Object.create(ExpansionController.prototype)
    Object.defineProperty(controller, 'element', { value: document.querySelector('section') })
    Object.defineProperty(controller, 'hasExpandTarget', { value: false })
    document.body.dataset.currentUserId = '10'
    controller.userId = '10'
    controller.rowIntents = new WeakMap()
    controller.manualExpansions = new WeakMap()
    controller.saveQueue = Promise.resolve()
    controller.currentCreativeId = null
    window.history.replaceState({}, '', '/creatives')
    controller.allExpanded = false
    row = document.querySelector('creative-tree-row')
    row.hasChildren = true
    children = document.querySelector('#creative-children-1')
    toggleFetch = jest.fn().mockResolvedValue({ ok: true, headers: new Headers(), json: async () => ({ success: true }) })
    global.fetch = (url, options) => url.endsWith('/fence')
      ? Promise.resolve({ ok: true, headers: new Headers(), json: async () => ({ expansion_save_fence: ++fenceSequence }) })
      : toggleFetch(url, options)
  })

  test('keeps an expanded boundary row open while the sentinel owns its first page', async () => {
    children.replaceChildren()
    children.dataset.pendingChildren = 'true'
    await controller.expandRow(row)
    expect(row.expanded).toBe(true)
    expect(toggleFetch).not.toHaveBeenCalled()
  })

  test('appends the next authorized child page while preserving filters', async () => {
    children.dataset.loaded = 'false'
    children.dataset.loadUrl = '/creatives/1/children.json?level=2'
    toggleFetch.mockResolvedValueOnce({ ok: true, json: async () => ({
      creatives: [{ id: 2 }], next_cursor: '3,2', more_label: 'More'
    }) }).mockResolvedValueOnce({ ok: true, json: async () => ({ creatives: [{ id: 3 }] }) })
    await controller.ensureLoaded(row, children)
    const more = Array.from(children.querySelectorAll('button')).find(button => button.textContent === 'More')
    more.click()
    await flush()
    const url = new URL(toggleFetch.mock.calls[1][0])
    expect(url.searchParams.get('level')).toBe('2')
    expect(url.searchParams.get('cursor')).toBe('3,2')
    expect(children.querySelectorAll('creative-tree-row')).toHaveLength(2)
    expect(more.isConnected).toBe(false)
  })

  test('keeps the next page button usable when loading the page fails', async () => {
    children.dataset.loaded = 'false'
    children.dataset.loadUrl = '/creatives/1/children.json'
    toggleFetch.mockResolvedValueOnce({ ok: true, json: async () => ({
      creatives: [{ id: 2 }], next_cursor: '3,2', more_label: 'More'
    }) }).mockResolvedValueOnce({ ok: false, status: 500 })
    const logError = jest.spyOn(console, 'error').mockImplementation(() => {})
    await controller.ensureLoaded(row, children)
    const more = Array.from(children.querySelectorAll('button')).find(button => button.textContent === 'More')
    more.click()
    await flush()
    expect(logError).toHaveBeenCalledWith(expect.objectContaining({ message: 'Failed to load children: 500' }))
    expect(more.isConnected).toBe(true)
    expect(more.disabled).toBe(false)
    expect(children.querySelectorAll('creative-tree-row')).toHaveLength(1)
    logError.mockRestore()
  })

  test('ignores a next page that resolves after its button was replaced', async () => {
    children.dataset.loaded = 'false'
    children.dataset.loadUrl = '/creatives/1/children.json'
    toggleFetch.mockResolvedValueOnce({ ok: true, json: async () => ({
      creatives: [{ id: 2 }], next_cursor: '3,2', more_label: 'More'
    }) }).mockResolvedValueOnce({ ok: true, json: async () => ({ creatives: [{ id: 3 }] }) })
    await controller.ensureLoaded(row, children)
    const more = Array.from(children.querySelectorAll('button')).find(button => button.textContent === 'More')
    more.click()
    more.remove()
    await flush()
    expect(children.querySelectorAll('creative-tree-row')).toHaveLength(1)
  })

  test('bulk toggles never persist loaded or asynchronously inserted branches', async () => {
    controller.toggleAll({ preventDefault() {} })
    await flush()
    await controller.saveQueue
    expect(row.expanded).toBe(true)
    const child = children.querySelector('creative-tree-row')
    child.hasChildren = true
    children.insertAdjacentHTML('beforeend', '<div id="creative-children-2" data-loaded="true"><creative-tree-row creative-id="3"></creative-tree-row></div>')
    controller.syncInitialState(child)
    await flush()
    await controller.saveQueue
    expect(child.expanded).toBe(true)
    controller.toggleAll({ preventDefault() {} })
    await controller.saveQueue
    expect(row.expanded).toBe(false)
    expect(toggleFetch).not.toHaveBeenCalled()
  })

  test('manual toggles during expand all save only the selected branch', async () => {
    controller.toggleAll({ preventDefault() {} })
    await flush()
    controller.toggleRow(row)
    controller.toggleRow(row)
    await flush()
    await controller.saveQueue
    expect(toggleFetch.mock.calls.map(([, options]) => JSON.parse(options.body))).toEqual([
      expect.objectContaining({ node_id: '1', expanded: false }),
      expect.objectContaining({ node_id: '1', expanded: true }),
    ])
  })

  test('collapse all skips all writes in a large loaded tree', async () => {
    children.innerHTML = Array.from({ length: 1000 }, (_, index) =>
      `<creative-tree-row creative-id="${index + 2}"></creative-tree-row>`).join('')
    controller.toggleAll({ preventDefault() {} })
    await flush()
    await controller.saveQueue
    controller.toggleAll({ preventDefault() {} })
    await controller.saveQueue
    expect(toggleFetch).not.toHaveBeenCalled()
    expect(Array.from(controller.element.querySelectorAll('creative-tree-row')).every((item) => item.expanded === false)).toBe(true)
  })

  test('collapse all keeps preferences for a row that lost its children', async () => {
    row.hasChildren = false
    row.expanded = true
    controller.allExpanded = true
    controller.toggleAll({ preventDefault() {} })
    await controller.saveQueue
    expect(toggleFetch).not.toHaveBeenCalled()
  })

  test('lazy loading retains the token reserved when expansion was requested', async () => {
    let finish
    controller.ensureLoaded = () => new Promise(resolve => { finish = resolve })
    const pending = controller.expandRow(row, { persist: true })
    const laterIntent = await reserveExpansionIntent('10')
    finish(true)
    await pending
    await controller.saveQueue
    const body = JSON.parse(toggleFetch.mock.calls[0][1].body)
    expect(body.expansion_intent).toBeLessThan(laterIntent.token)
  })

  test('does not save a manual expansion when the branch loads empty', async () => {
    children.replaceChildren()
    await controller.expandRow(row, { persist: true })
    await controller.saveQueue
    expect(row.expanded).toBe(false)
    expect(toggleFetch).not.toHaveBeenCalled()
  })

  test.each([true, false])('bulk display (%s) preserves a pending manual expansion', async (expanded) => {
    let finish
    const loading = new Promise(resolve => { finish = resolve })
    controller.ensureLoaded = () => loading
    const pending = controller.expandRow(row, { persist: true })
    const event = { preventDefault() {} }
    controller.toggleAll(event)
    if (!expanded) controller.toggleAll(event)
    finish(true)
    await pending
    await controller.saveQueue

    expect(row.expanded).toBe(expanded)
    expect(toggleFetch).toHaveBeenCalledTimes(1)
    expect(JSON.parse(toggleFetch.mock.calls[0][1].body)).toMatchObject({ node_id: '1', expanded: true })
  })

  test('a collapse wins over an unfinished lazy expansion', async () => {
    let finish
    controller.ensureLoaded = () => new Promise((resolve) => { finish = resolve })
    const pending = controller.expandRow(row, { persist: true })
    controller.collapseRow(row, { persist: true })
    finish(true)
    await pending
    await controller.saveQueue
    expect(row.expanded).toBe(false)
    expect(children.style.display).toBe('none')
    expect(toggleFetch).toHaveBeenCalledTimes(1)
    expect(JSON.parse(toggleFetch.mock.calls[0][1].body).expanded).toBe(false)
  })

  test('save requests are serialized and retain their context', async () => {
    let finish
    toggleFetch.mockImplementationOnce(() => new Promise((resolve) => { finish = resolve }))
    controller.saveExpansionState('1', true)
    controller.currentCreativeId = '9'
    controller.saveExpansionState('1', false)
    await flush()
    expect(toggleFetch).toHaveBeenCalledTimes(1)
    finish({ ok: true, headers: new Headers(), json: async () => ({ success: true }) })
    await controller.saveQueue
    expect(toggleFetch.mock.calls.map(([, options]) => JSON.parse(options.body))).toEqual([
      { expansion_intent: expect.any(Number), intent_source: expect.any(String), expansion_save_fence: expect.any(Number), expected_user_id: '10', creative_id: null, node_id: '1', expanded: true },
      { expansion_intent: expect.any(Number), intent_source: expect.any(String), expansion_save_fence: expect.any(Number), expected_user_id: '10', creative_id: '9', node_id: '1', expanded: false },
    ])
  })
  test('writes from replacement controllers wait for the previous screen queue', async () => {
    let finish
    toggleFetch.mockImplementationOnce(() => new Promise((resolve) => { finish = resolve }))
    controller.connect()
    controller.saveExpansionState('1', true)
    controller.saveExpansionState('2', true)
    await flush()
    controller.disconnect()
    const replacement = Object.create(ExpansionController.prototype)
    Object.defineProperty(replacement, 'element', { value: controller.element })
    Object.defineProperty(replacement, 'hasExpandTarget', { value: false })
    replacement.connect()
    replacement.collapseRow(row, { persist: true })
    await flush()
    expect(toggleFetch).toHaveBeenCalledTimes(1)
    finish({ ok: true, headers: new Headers(), json: async () => ({ success: true }) })
    await replacement.saveQueue
    expect(toggleFetch.mock.calls.map(([, options]) => JSON.parse(options.body))).toEqual([
      { expansion_intent: expect.any(Number), intent_source: expect.any(String), expansion_save_fence: expect.any(Number), expected_user_id: '10', creative_id: null, node_id: '1', expanded: true },
      { expansion_intent: expect.any(Number), intent_source: expect.any(String), expansion_save_fence: expect.any(Number), expected_user_id: '10', creative_id: null, node_id: '2', expanded: true },
      { expansion_intent: expect.any(Number), intent_source: expect.any(String), expansion_save_fence: expect.any(Number), expected_user_id: '10', creative_id: null, node_id: '1', expanded: false },
    ])
    replacement.disconnect()
  })

  test('disconnect invalidates an unfinished expansion before reconnecting', async () => {
    controller.connect()
    let finish
    controller.ensureLoaded = () => new Promise((resolve) => { finish = resolve })
    const pending = controller.expandRow(row, { persist: true })
    controller.disconnect()
    controller.connect()
    finish(true)
    await pending
    expect(toggleFetch).not.toHaveBeenCalled()
    expect(row.expanded).toBe(false)
    controller.disconnect()
  })

  test.each(['20', ''])('drops queued writes when the user changes to %s', async (userId) => {
    let finish
    toggleFetch.mockImplementationOnce(() => new Promise((resolve) => { finish = resolve }))
    controller.connect()
    controller.saveExpansionState('1', true)
    controller.saveExpansionState('2', true)
    await flush()
    controller.disconnect()
    document.body.dataset.currentUserId = userId
    const oldQueue = controller.saveQueue
    finish({ ok: true, headers: new Headers(), json: async () => ({ success: true }) })
    await oldQueue
    expect(toggleFetch).toHaveBeenCalledTimes(1)
    expect(JSON.parse(toggleFetch.mock.calls[0][1].body).expected_user_id).toBe('10')
    controller.connect()
    controller.saveExpansionState('3', false)
    await controller.saveQueue
    expect(toggleFetch).toHaveBeenCalledTimes(userId ? 2 : 1)
    if (userId) expect(JSON.parse(toggleFetch.mock.calls[1][1].body).expected_user_id).toBe(userId)
    controller.disconnect()
  })

  test('a stalled save is aborted and a replacement controller can persist within the timeout', async () => {
    jest.useFakeTimers()
    try {
      toggleFetch.mockImplementationOnce(() => new Promise(() => {}))
      controller.connect()
      controller.saveExpansionState('1', true)
      await jest.advanceTimersByTimeAsync(0)
      const signal = toggleFetch.mock.calls[0][1].signal
      controller.disconnect()
      const replacement = Object.create(ExpansionController.prototype)
      Object.defineProperty(replacement, 'element', { value: controller.element })
      Object.defineProperty(replacement, 'hasExpandTarget', { value: false })
      replacement.connect()
      replacement.collapseRow(row, { persist: true })
      await jest.advanceTimersByTimeAsync(9999)
      expect(toggleFetch).toHaveBeenCalledTimes(1)
      expect(signal.aborted).toBe(false)
      await jest.advanceTimersByTimeAsync(1)
      await replacement.saveQueue
      expect(signal.aborted).toBe(true)
      expect(toggleFetch).toHaveBeenCalledTimes(2)
      const earlier = JSON.parse(toggleFetch.mock.calls[0][1].body)
      const later = JSON.parse(toggleFetch.mock.calls[1][1].body)
      expect(later.expanded).toBe(false)
      expect(later.expansion_save_fence).toBeGreaterThan(earlier.expansion_save_fence)
      expect(jest.getTimerCount()).toBe(0)
      replacement.disconnect()
    } finally {
      jest.useRealTimers()
    }
  })

  test.each(['success', 'failure'])('clears the save timeout after %s', async (outcome) => {
    jest.useFakeTimers()
    try {
      if (outcome === 'failure') toggleFetch.mockRejectedValueOnce(new Error('offline'))
      controller.saveExpansionState('1', true)
      await controller.saveQueue
      const signal = toggleFetch.mock.calls[0][1].signal
      expect(jest.getTimerCount()).toBe(0)
      await jest.advanceTimersByTimeAsync(10000)
      expect(signal.aborted).toBe(false)
    } finally {
      jest.useRealTimers()
    }
  })

  test('a rejected save does not block later writes', async () => {
    toggleFetch.mockRejectedValueOnce(new Error('offline'))
    controller.saveExpansionState('1', true)
    controller.saveExpansionState('1', false)
    await controller.saveQueue
    expect(toggleFetch).toHaveBeenCalledTimes(2)
    expect(JSON.parse(toggleFetch.mock.calls[1][1].body).expanded).toBe(false)
  })


  test('a branch that failed to load can be opened again', async () => {
    const logError = jest.spyOn(console, 'error').mockImplementation(() => {})
    children.replaceChildren()
    children.dataset.loaded = 'false'
    children.dataset.loadUrl = '/creatives/1/children.json'
    toggleFetch.mockResolvedValueOnce({ ok: false, status: 500 })
    await controller.expandRow(row)
    expect(row.expanded).toBe(false)
    expect(row.hasChildren).toBe(true)
    expect(children.dataset.loaded).toBe('false')

    toggleFetch.mockResolvedValueOnce({ ok: true, json: async () => ({ creatives: [{ id: 2 }] }) })
    await controller.expandRow(row)
    expect(row.expanded).toBe(true)
    expect(children.querySelectorAll('creative-tree-row')).toHaveLength(1)
    logError.mockRestore()
  })
})
