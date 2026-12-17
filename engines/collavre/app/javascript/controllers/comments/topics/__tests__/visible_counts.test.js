import { jest } from '@jest/globals'
import { VisibleCounts, snapshotUrl } from '../visible_counts'

const originalObserver = global.IntersectionObserver
const originalFetch = global.fetch
let intersect, controller, counts
const row = id => ({ dataset: { id: String(id) } })
const enter = target => ({ target, isIntersecting: true })

beforeEach(() => {
    global.IntersectionObserver = class {
        constructor(callback) { intersect = callback }
        unobserve = jest.fn()
    }
    global.fetch = jest.fn(async url => ({
        ok: true, json: async () => ({ topics: url.split('=')[1].split(',').map(id => ({ id })) })
    }))
    controller = { topics: [{ id: 3, parent_topic_id: 1 }, { id: 4, parent_topic_id: 2 }], scheduleUnreadCountRefresh: jest.fn() }
    counts = new VisibleCounts(controller)
})

afterEach(() => {
    global.IntersectionObserver = originalObserver
    global.fetch = originalFetch
})

test('opts in only when the browser supports observing the strip', () => {
    expect(snapshotUrl(7)).toBe('/creatives/7/topics?counts=defer')
    expect(snapshotUrl(7, 'ids')).toBe('/creatives/7/topics?archive=ids&counts=defer')
    delete global.IntersectionObserver
    expect(snapshotUrl(7)).toBe('/creatives/7/topics')
})

test('deduplicates popup and strip, follows scrolling and includes only visible families', async () => {
    const first = row(1), duplicate = row(1), second = row(2)
    intersect([enter(first), enter(duplicate), { target: second, isIntersecting: false }])
    expect(controller.scheduleUnreadCountRefresh).toHaveBeenCalledWith(true)
    await counts.fetch(7)
    expect(fetch).toHaveBeenCalledWith('/creatives/7/topics?count_ids=1,3')
    counts.remove(duplicate)
    expect(counts.observer.unobserve).toHaveBeenCalledWith(duplicate)
    intersect([{ target: first, isIntersecting: false }, enter(second)])
    await counts.fetch(7)
    expect(fetch).toHaveBeenLastCalledWith('/creatives/7/topics?count_ids=2,4')
    intersect([enter(first)])
    await counts.fetch(7)
    expect(fetch).toHaveBeenCalledTimes(2)
    expect(controller.scheduleUnreadCountRefresh).toHaveBeenCalledTimes(2)
})

test('an in-flight read invalidates old results and failed requests can retry', async () => {
    intersect([enter(row(2))])
    const pending = counts.fetch(7)
    counts.invalidate()
    expect(await pending).toBeUndefined()
    fetch.mockResolvedValueOnce({ ok: false })
    expect(await counts.fetch(7)).toBeUndefined()
    expect((await counts.fetch(7)).topics).toHaveLength(2)
})

test('bounds queries for large families', async () => {
    controller.topics = Array.from({ length: 100 }, (_, i) => ({ id: i + 2, parent_topic_id: 1 }))
    intersect([enter(row(1))])
    expect((await counts.fetch(7)).topics).toHaveLength(101)
    expect(fetch).toHaveBeenCalledTimes(2)
    expect(fetch).toHaveBeenLastCalledWith('/creatives/7/topics?count_ids=101')
})
