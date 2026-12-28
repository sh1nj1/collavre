/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'

const csrfFetch = jest.fn()
jest.unstable_mockModule('../../../lib/api/csrf_fetch', () => ({ default: csrfFetch }))

const { default: NoticeReads } = await import('../notice_reads')

describe('NoticeReads', () => {
  let list
  let reads
  let notify
  let observer
  let hidden

  const lines = () => Array.from(list.querySelectorAll('.comment-byline'))
  const unread = () => list.querySelectorAll('.unread').length
  const show = (...targets) => notify(targets.map((target) => ({ target, intersectionRatio: 1 })))
  const wait = (ms) => jest.advanceTimersByTimeAsync(ms)
  const sentIds = () => csrfFetch.mock.calls.map(([, options]) => JSON.parse(options.body).comment_ids)
  const saved = (remaining) => ({ ok: true, json: async () => ({ remaining }) })
  const setHidden = (value) => {
    hidden = value
    document.dispatchEvent(new Event('visibilitychange'))
  }
  const start = (count) => {
    const rows = Array.from({ length: count }, (_, index) =>
      `<div class="inbox-notice unread" data-comment-id="${index + 1}"><div class="comment-byline"></div></div>`)
    document.body.innerHTML = `<div id="list"><button data-attention-action="read"></button>${rows.join('')}</div>`
    list = document.getElementById('list')
    reads = new NoticeReads(list, '/read_visible')
    reads.observe(list)
  }

  beforeEach(() => {
    jest.useFakeTimers()
    hidden = false
    jest.spyOn(document, 'hidden', 'get').mockImplementation(() => hidden)
    csrfFetch.mockReset().mockResolvedValue(saved(1))
    window.IntersectionObserver = class {
      constructor(callback) {
        notify = callback
        observer = this
        this.observe = jest.fn()
        this.unobserve = jest.fn()
        this.disconnect = jest.fn()
      }
    }
  })

  afterEach(() => {
    reads.stop()
    jest.restoreAllMocks()
    jest.useRealTimers()
    delete window.IntersectionObserver
    document.body.innerHTML = ''
  })

  test('a hidden tab reads nothing and restarts the delay when shown again', async () => {
    start(1)
    show(...lines())
    await wait(300)
    setHidden(true)
    await wait(1000)
    expect(csrfFetch).not.toHaveBeenCalled()

    setHidden(false)
    await wait(500)
    expect(csrfFetch).not.toHaveBeenCalled()
    await wait(100)
    expect(sentIds()).toEqual([['1']])
  })

  test('a tab hidden just before the save sends nothing', async () => {
    start(1)
    show(...lines())
    hidden = true
    await wait(600)
    expect(csrfFetch).not.toHaveBeenCalled()
    expect(unread()).toBe(1)
  })

  test('stop drops the pending read and every listener', async () => {
    start(1)
    show(...lines())
    reads.stop()
    setHidden(false)
    await wait(1000)
    expect(observer.disconnect).toHaveBeenCalled()
    expect(csrfFetch).not.toHaveBeenCalled()
  })

  test.each([[0, false], [3, true]])('with %i left, read all present is %s', async (remaining, present) => {
    start(1)
    csrfFetch.mockResolvedValue(saved(remaining))
    show(...lines())
    await wait(600)
    expect(unread()).toBe(0)
    expect(observer.unobserve).toHaveBeenCalledWith(lines()[0])
    expect(Boolean(list.querySelector('[data-attention-action="read"]'))).toBe(present)
  })

  test.each([
    ['a network error', () => csrfFetch.mockRejectedValueOnce(new Error('offline'))],
    ['a refused request', () => csrfFetch.mockResolvedValueOnce({ ok: false })],
  ])('%s keeps the dot and retries on the next visibility change', async (_name, fail) => {
    start(1)
    fail()
    show(...lines())
    await wait(2000)
    expect(csrfFetch).toHaveBeenCalledTimes(1)
    expect(unread()).toBe(1)

    setHidden(false)
    await wait(600)
    expect(csrfFetch).toHaveBeenCalledTimes(2)
    expect(unread()).toBe(0)
  })

  test('a line removed from the list is forgotten', async () => {
    start(1)
    show(...lines())
    lines()[0].closest('.inbox-notice').remove()
    await wait(1000)
    expect(csrfFetch).not.toHaveBeenCalled()
  })

  test('more than a hundred lines are saved in batches', async () => {
    start(101)
    show(...lines())
    await wait(1200)
    expect(sentIds().map((ids) => ids.length)).toEqual([100, 1])
    expect(unread()).toBe(0)
  })
})
