/**
 * @jest-environment jsdom
 */

import { jest } from '@jest/globals'

const subscribeToCreatives = jest.fn()

jest.unstable_mockModule('../../../services/creatives_channel', () => ({
  subscribeToCreatives,
}))

const { Application } = await import('@hotwired/stimulus')
const SyncController = (await import('../sync_controller')).default

describe('CreativesSyncController subscribe timing', () => {
  let application
  let container

  beforeEach(() => {
    subscribeToCreatives.mockReset()
    subscribeToCreatives.mockReturnValue({
      cleanup: jest.fn(),
      sendEditing: jest.fn(),
      sendStoppedEditing: jest.fn(),
    })

    container = document.createElement('div')
    container.id = 'sync-root'
    container.setAttribute('data-controller', 'creatives--sync')
    container.setAttribute('data-creatives--sync-root-id-value', '991')
    document.body.appendChild(container)

    const stream = document.createElement('turbo-cable-stream-source')
    stream.className = 'creative-tree-stream'
    document.body.append(stream)
    application = Application.start()
    application.register('creatives--sync', SyncController)
  })

  afterEach(() => {
    application.stop()
    document.body.innerHTML = ''
  })

  test('only a reconnection of the CRUD stream schedules a catch-up', async () => {
    const stream = document.querySelector('.creative-tree-stream')
    const refetch = jest.fn()
    document.addEventListener('creative-sync:refetch', refetch)
    await new Promise(resolve => setTimeout(resolve, 0))
    stream.setAttribute('connected', '')
    await Promise.resolve()
    expect(refetch).not.toHaveBeenCalled()
    stream.removeAttribute('connected')
    stream.setAttribute('connected', '')
    await Promise.resolve()
    expect(refetch).toHaveBeenCalledTimes(1)
    expect(refetch.mock.calls[0][0].detail).toEqual({ reconnect: true })
    container.remove()
    await new Promise(resolve => setTimeout(resolve, 0))
    stream.removeAttribute('connected')
    stream.setAttribute('connected', '')
    await Promise.resolve()
    expect(refetch).toHaveBeenCalledTimes(1)
    document.removeEventListener('creative-sync:refetch', refetch)
  })

  test('every connection of the CRUD stream asks for missed delete outcomes', async () => {
    const stream = document.querySelector('.creative-tree-stream')
    const connected = jest.fn()
    document.addEventListener('creative-tree-stream:connected', connected)
    await new Promise(resolve => setTimeout(resolve, 0))
    expect(connected).not.toHaveBeenCalled()
    stream.setAttribute('connected', '')
    await Promise.resolve()
    expect(connected).toHaveBeenCalledTimes(1)
    stream.removeAttribute('connected')
    stream.setAttribute('connected', '')
    await Promise.resolve()
    expect(connected).toHaveBeenCalledTimes(2)

    // A tree rendered under a live stream has no transition to wait for.
    container.replaceWith(container.cloneNode(true))
    await new Promise(resolve => setTimeout(resolve, 0))
    expect(connected).toHaveBeenCalledTimes(3)
    document.removeEventListener('creative-tree-stream:connected', connected)
  })

  test('session submission clears the browser cache', async () => {
    const previous = global.indexedDB
    global.indexedDB = { deleteDatabase: jest.fn() }
    try {
      await new Promise(resolve => setTimeout(resolve, 0))
      const form = document.createElement('form')
      container.append(form)
      form.action = '/creatives'
      form.dispatchEvent(new Event('submit'))
      expect(indexedDB.deleteDatabase).not.toHaveBeenCalled()
      form.action = '/session'
      form.dispatchEvent(new Event('submit'))
      expect(indexedDB.deleteDatabase).toHaveBeenCalledWith('collavre-tree-v1')
    } finally {
      global.indexedDB = previous
    }
  })

  test('does NOT subscribe immediately when rootIdValue > 0 — waits for tree to load', async () => {
    await new Promise((resolve) => setTimeout(resolve, 0))

    expect(subscribeToCreatives).not.toHaveBeenCalled()
  })

  test('subscribes after creative-tree:updated event fires', async () => {
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(subscribeToCreatives).not.toHaveBeenCalled()

    container.dispatchEvent(
      new CustomEvent('creative-tree:updated', { bubbles: true }),
    )

    expect(subscribeToCreatives).toHaveBeenCalledTimes(1)
    expect(subscribeToCreatives).toHaveBeenCalledWith(991, expect.any(Object))
  })

  test('subscribes only once even if creative-tree:updated fires multiple times', async () => {
    await new Promise((resolve) => setTimeout(resolve, 0))

    container.dispatchEvent(new CustomEvent('creative-tree:updated', { bubbles: true }))
    container.dispatchEvent(new CustomEvent('creative-tree:updated', { bubbles: true }))
    container.dispatchEvent(new CustomEvent('creative-tree:updated', { bubbles: true }))

    expect(subscribeToCreatives).toHaveBeenCalledTimes(1)
  })

  test('subscribes immediately when tree is already loaded (Turbo cache restore)', async () => {
    // Simulate Turbo restoring a cached tree page: data-loaded is already set
    // before sync_controller connects, so tree_controller skips load() and
    // never dispatches creative-tree:updated.
    const cached = document.createElement('div')
    cached.id = 'sync-cached'
    cached.setAttribute('data-controller', 'creatives--cached-sync')
    cached.setAttribute('data-creatives--cached-sync-root-id-value', '991')
    cached.setAttribute('data-loaded', 'true')
    cached.innerHTML = '<creative-tree-row creative-id="1"></creative-tree-row>'
    document.body.appendChild(cached)

    application.register('creatives--cached-sync', SyncController)
    await new Promise((resolve) => setTimeout(resolve, 0))

    expect(subscribeToCreatives).toHaveBeenCalledTimes(1)
    expect(subscribeToCreatives).toHaveBeenCalledWith(991, expect.any(Object))
  })

  test('a row arriving after the page was left opens no subscription', async () => {
    const root = document.createElement('div')
    root.setAttribute('data-controller', 'creatives--sync')
    document.body.appendChild(root)
    await new Promise((resolve) => setTimeout(resolve, 0))
    const controller = application.getControllerForElementAndIdentifier(root, 'creatives--sync')
    controller.inferAndSubscribe()
    root.remove()
    await new Promise((resolve) => setTimeout(resolve, 0))
    subscribeToCreatives.mockClear()
    root.innerHTML = '<creative-tree-row parent-id="5"></creative-tree-row>'
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(subscribeToCreatives).not.toHaveBeenCalled()
  })
})
