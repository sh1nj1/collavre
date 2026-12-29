/**
 * @jest-environment jsdom
 */

import { jest } from '@jest/globals'

const csrfFetch = jest.fn()

jest.unstable_mockModule('../csrf_fetch', () => ({ default: csrfFetch }))

const creativesApi = await import('../creatives')

describe('creatives API workspace invalidation', () => {
  afterEach(() => {
    csrfFetch.mockReset()
  })

  test.each([
    [false, '/creatives/42'],
    [true, '/creatives/42?delete_with_children=true&background=true'],
  ])('requests a non-navigational JSON delete with children=%s', async (withChildren, url) => {
    const response = { ok: true, status: 204 }
    csrfFetch.mockResolvedValue(response)

    await expect(creativesApi.destroy(42, withChildren)).resolves.toBe(response)

    expect(csrfFetch).toHaveBeenCalledWith(url, {
      method: 'DELETE',
      headers: { Accept: 'application/json' },
    })
  })

  test.each([{ workspace_content: { content_id: 2 } }, { workspace_parent_id: 3 }])('passes save scope without consuming the response %j', async data => {
    const listener = jest.fn()
    document.addEventListener('workspace-tree:invalidate', listener, { once: true })
    const response = { ok: true, clone: () => ({ json: async () => data }) }
    csrfFetch.mockResolvedValue(response)
    await expect(creativesApi.save('/creatives/2', 'PATCH', new FormData())).resolves.toBe(response)
    expect(listener.mock.calls[0][0].detail).toEqual({ content: data.workspace_content, createdUnder: data.workspace_parent_id })
  })

  test('falls back to full invalidation when a successful save returns invalid JSON', async () => {
    const listener = jest.fn()
    document.addEventListener('workspace-tree:invalidate', listener, { once: true })
    const response = { ok: true, clone: () => ({ json: async () => JSON.parse('invalid') }) }
    csrfFetch.mockResolvedValue(response)

    await expect(creativesApi.save('/creatives/2', 'PATCH', new FormData())).resolves.toBe(response)

    expect(listener.mock.calls[0][0].detail).toBeNull()
  })

  test('does not invalidate the tree on a failed save', async () => {
    const listener = jest.fn()
    document.addEventListener('workspace-tree:invalidate', listener)
    const response = { ok: false, status: 422 }
    csrfFetch.mockResolvedValue(response)

    await expect(creativesApi.save('/creatives/2', 'PATCH', new FormData())).resolves.toBe(response)

    document.removeEventListener('workspace-tree:invalidate', listener)
    expect(listener).not.toHaveBeenCalled()
  })

  test('invalidates the workspace tree after a successful mutation', async () => {
    const listener = jest.fn()
    document.addEventListener('workspace-tree:invalidate', listener)
    csrfFetch.mockResolvedValue({ ok: true })

    await creativesApi.archive(42)

    expect(listener).toHaveBeenCalledTimes(1)
    document.removeEventListener('workspace-tree:invalidate', listener)
  })

  test('leaves a delete to the caller\'s creative-destroyed event instead of a refetch', async () => {
    const listener = jest.fn()
    document.addEventListener('workspace-tree:invalidate', listener)
    csrfFetch.mockResolvedValue({ ok: true })

    await creativesApi.destroy(42)

    expect(listener).not.toHaveBeenCalled()
    document.removeEventListener('workspace-tree:invalidate', listener)
  })

  test('does not invalidate the workspace tree after a failed mutation', async () => {
    const listener = jest.fn()
    document.addEventListener('workspace-tree:invalidate', listener)
    csrfFetch.mockResolvedValue({ ok: false })

    await creativesApi.archive(42)

    expect(listener).not.toHaveBeenCalled()
    document.removeEventListener('workspace-tree:invalidate', listener)
  })

  test('creates a rich-authored Markdown creative from a picker title', async () => {
    const listener = jest.fn()
    document.addEventListener('workspace-tree:invalidate', listener)
    csrfFetch.mockResolvedValue({ ok: true, json: () => Promise.resolve({ id: 17 }) })

    await expect(creativesApi.createFromTitle('New page')).resolves.toEqual({ id: 17 })

    const [, options] = csrfFetch.mock.calls[0]
    expect(csrfFetch.mock.calls[0][0]).toBe('/creatives')
    expect(options.method).toBe('POST')
    expect(options.body.get('creative[markdown_source]')).toBe('New page')
    expect(options.body.get('creative[content_type_input]')).toBe('markdown')
    expect(options.body.get('creative[markdown_editor]')).toBe('rich')
    expect(listener).toHaveBeenCalledTimes(1)
    document.removeEventListener('workspace-tree:invalidate', listener)
  })

  test('rejects a failed picker creation without invalidating the workspace tree', async () => {
    const listener = jest.fn()
    document.addEventListener('workspace-tree:invalidate', listener)
    csrfFetch.mockResolvedValue({ ok: false, status: 422 })

    await expect(creativesApi.createFromTitle('Invalid')).rejects.toThrow(
      'Failed to create creative: 422',
    )
    expect(listener).not.toHaveBeenCalled()
    document.removeEventListener('workspace-tree:invalidate', listener)
  })

  test.each([
    ['get', 42], ['loadChildren', '/creatives/42/children'], ['browse', 42], ['search', 'x'],
  ])('%s rejects a failed request instead of returning its JSON error body', async (read, argument) => {
    csrfFetch.mockResolvedValue({ ok: false, status: 500, json: async () => ({ error: 'boom' }) })

    await expect(creativesApi[read](argument)).rejects.toThrow('Creative request failed: 500')
  })
})
