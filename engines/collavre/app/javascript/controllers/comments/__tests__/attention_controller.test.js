/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'
const confirmDialog = jest.fn()
const alertDialog = jest.fn()
jest.unstable_mockModule('../../../lib/utils/dialog', () => ({ alertDialog, confirmDialog, promptDialog: jest.fn() }))

const csrfFetch = jest.fn()
const renderMarkdownInContainer = jest.fn()
jest.unstable_mockModule('../../../lib/api/csrf_fetch', () => ({ default: csrfFetch }))
jest.unstable_mockModule('../../../lib/utils/markdown', () => ({ renderMarkdownInContainer }))
const beginAttentionReply = jest.fn()
const endAttentionReply = jest.fn()
jest.unstable_mockModule('../attention_reply', () => ({ beginAttentionReply, endAttentionReply }))

const { Application } = await import('@hotwired/stimulus')
const { default: AttentionController } = await import('../attention_controller')

const tick = () => new Promise((resolve) => setTimeout(resolve, 0))
const T = 'data-comments--attention-target'

const FIXTURE = `
  <div id="comments-popup" data-controller="comments--attention" data-creative-id="7"
       data-comments--attention-url-value="/inbox_attentions" data-comments--attention-inbox-id-value="7"
       data-comments--attention-failed-text-value="Failed." data-comments--attention-reply-placeholder-value="Answer here">
    <div id="comment-topics">
      <button class="topic-tag topic-attention" hidden ${T}="chip" data-action="click->comments--attention#toggle">
        <span ${T}="count" hidden></span></button>
      <span class="topic-tag active" data-id="11">Main</span>
      <span class="topic-tag" data-id="12">System</span>
    </div>
    <section hidden ${T}="pane">
      ${['all', 'pending', 'snoozed', 'done'].map((state) => `
        <button data-state="${state}" aria-pressed="${state === 'pending'}" ${T}="state"
                data-action="click->comments--attention#pickState">${state}
          ${state === 'pending' ? `<span ${T}="pendingCount"></span>` : ''}</button>`).join('')}
      <select ${T}="sort" data-action="change->comments--attention#load">
        <option value="oldest">Oldest first</option><option value="newest">Newest first</option>
      </select>
      <select ${T}="kind" data-action="change->comments--attention#load">
        <option value=""></option><option value="approval">Approval</option></select>
      <turbo-frame id="inbox-attention-list" ${T}="list"
                   data-action="change->comments--attention#noticeSelection turbo:before-frame-render->comments--attention#beforeFrameRender click->comments--attention#act"></turbo-frame>
    </section>
  </div>
  <button class="inbox-menu-btn"></button>`

const ROWS = (count) => `
  <div class="attention-rows" data-attention-count="${count}">
    <div class="attention-item">
      <div class="comment-byline"><strong> Astra </strong></div>
      <div class="comment-content">Nine or three?</div>
      <textarea data-approval-reason>Ready</textarea>
      <button data-attention-action="decide" data-url="/creatives/3/comments/5/approve">Approve</button>
      <button data-attention-action="reply" data-alarm-id="41" data-topic-id="12">Reply</button>
      <button data-attention-action="update" data-url="/inbox_attentions/1/resolve">Done</button>
      <span class="plain">text</span>
    </div>
  </div>`

describe('comments--attention', () => {
  let application
  let popup
  let count

  const q = (selector) => popup.querySelector(selector)
  const target = (name) => q(`[${T}="${name}"]`)
  const pane = () => target('pane')
  const list = () => target('list')
  const chip = () => target('chip')
  const topicChange = (detail) => popup.dispatchEvent(new CustomEvent('comments--topics:change', { detail }))
  const fire = (name, detail) => popup.dispatchEvent(new CustomEvent(name, { detail }))
  const inboxClick = (button) => document.dispatchEvent(new CustomEvent('creative-comments-click', { detail: { button } }))
  const frameLoad = (html, frame = list()) => {
    const incoming = document.createElement('turbo-frame')
    incoming.innerHTML = html
    const detail = { render: (target, source) => target.replaceChildren(...source.childNodes) }
    frame.dispatchEvent(new CustomEvent('turbo:before-frame-render', { bubbles: true, detail }))
    detail.render(frame, incoming)
  }
  const enterInbox = async () => {
    topicChange({ topicId: 11, isInbox: true, inboxFallback: true })
    await tick()
  }

  test('partial topic events preserve inbox availability only inside the own inbox', async () => {
    await enterInbox()
    topicChange({ topicId: 13, mainTopicId: 11 })
    expect(chip().hidden).toBe(false)
    popup.dataset.creativeId = '8'
    topicChange({ topicId: 14 })
    expect(chip().hidden).toBe(true)
  })

  beforeEach(async () => {
    count = 2
    global.fetch = jest.fn(async () => ({ ok: true, json: async () => ({ count }) }))
    csrfFetch.mockReset().mockResolvedValue({ ok: true })
    renderMarkdownInContainer.mockReset()
    beginAttentionReply.mockReset()
    endAttentionReply.mockReset()
    alertDialog.mockReset()
    document.body.innerHTML = FIXTURE
    popup = document.getElementById('comments-popup')
    list().reload = jest.fn()
    application = Application.start()
    application.register('comments--attention', AttentionController)
    await tick()
  })

  test('only selected notices are deleted after confirmation', async () => {
    await enterInbox()
    chip().click()
    frameLoad(`<button hidden data-attention-action="delete"><span></span></button>
      <div class="inbox-notice"><input class="comment-select-checkbox" type="checkbox" value="12">
      <input class="comment-select-checkbox" type="checkbox" value="13"></div>`)
    const button = q('[data-attention-action="delete"]')
    q('input').click()
    expect(button.hidden).toBe(false)
    expect(button.textContent).toBe('(1)')
    confirmDialog.mockResolvedValueOnce(false).mockResolvedValueOnce(true)
    button.click()
    await tick()
    expect(csrfFetch).not.toHaveBeenCalled()
    button.click()
    await tick()
    expect(csrfFetch).toHaveBeenCalledWith('/creatives/7/comments/batch_destroy',
      expect.objectContaining({ method: 'DELETE', body: JSON.stringify({ comment_ids: ['12'] }) }))
    q('input').click()
    expect(button.hidden).toBe(true)
  })

  test('only bylines still visible after the delay lose their dots', async () => {
    await enterInbox()
    chip().click()
    let notify
    window.IntersectionObserver = class {
      constructor(callback) { notify = callback }
      observe() {}
      unobserve() {}
      disconnect() {}
    }
    jest.useFakeTimers()
    try {
      frameLoad([1, 2].map(id => `<div class="inbox-notice unread" data-comment-id="${id}"><div class="comment-byline"></div></div>`).join(''))
      const [first, second] = list().querySelectorAll('.comment-byline')
      notify([first, second].map(target => ({ target, intersectionRatio: 1 })))
      notify([{ target: second, intersectionRatio: 0 }])
      csrfFetch.mockResolvedValueOnce({ ok: true, json: async () => ({ remaining: 1 }) })
      await jest.advanceTimersByTimeAsync(600)
      expect(csrfFetch).toHaveBeenCalledWith('/inbox_attentions/read_visible',
        expect.objectContaining({ body: JSON.stringify({ comment_ids: ['1'] }) }))
      expect(first.closest('.unread')).toBeNull()
      expect(second.closest('.unread')).toBeTruthy()
    } finally {
      jest.useRealTimers()
      delete window.IntersectionObserver
    }
  })

  afterEach(() => {
    localStorage.clear()
    // Stopping the application leaves document listeners of the last popup behind.
    application.getControllerForElementAndIdentifier(popup, 'comments--attention')?.disconnect()
    application.stop()
    document.body.innerHTML = ''
  })

  test.each([
    [200, 500, false, 272],
    [400, 500, true, 296],
    [210, 300, true, 106],
    [700, 900, true, 596],
  ])('positions Later at %i within a list ending at %i', async (top, bottom, above, height) => {
    list().innerHTML = `
      <details class="attention-snooze" data-action="toggle->comments--attention#showSnoozeOptions">
        <summary>Later</summary><div class="attention-snooze-menu"></div>
      </details>`
    const details = list().querySelector('details')
    const menu = details.lastElementChild
    list().getBoundingClientRect = () => ({ top: 100, bottom, left: 20, right: 320 })
    details.getBoundingClientRect = () => ({ top, bottom: top + 24, right: 150 })
    menu.getBoundingClientRect = jest.fn(() => ({ width: 200, height: 150 }))
    await tick()
    details.open = true
    await tick()
    expect(menu.classList.contains('opens-above')).toBe(above)
    expect(menu.style.maxHeight).toBe(`${height}px`)
    expect(menu.style.right).toBe('-70px')
    details.open = false
    await tick()
    expect(menu.getBoundingClientRect).toHaveBeenCalledTimes(1)
  })

  test('previews the inbox fallback before presence starts and reports both tab transitions', () => {
    const controller = application.getControllerForElementAndIdentifier(popup, 'comments--attention')
    const states = []
    jest.spyOn(controller, 'presence', 'get').mockReturnValue({
      reportViewingTopic: () => states.push(popup.classList.contains('attention-active')),
    })
    inboxClick(document.querySelector('.inbox-menu-btn'))
    topicChange({ topicId: '11', isInbox: true, inboxFallback: true, attentionTopicId: 8 })
    expect(popup.classList.contains('attention-active')).toBe(true)
    fire('comments-popup:opened', { restoreSelection: true })
    chip().click()
    expect(states).toEqual([true, false])
  })

  test('shows the chip with the waiting count only in the own inbox', async () => {
    await enterInbox()
    expect(chip().hidden).toBe(false)
    expect(global.fetch).toHaveBeenCalledWith('/inbox_attentions/count', expect.anything())
    expect(target('count').textContent).toBe('2')
    expect(target('count').hidden).toBe(false)
    expect(target('pendingCount').textContent).toBe('2')

    topicChange({ topicId: 11, isInbox: false })
    expect(chip().hidden).toBe(true)

    popup.dataset.effectiveCreativeId = '99'
    topicChange({ topicId: 11, isInbox: true })
    expect(chip().hidden).toBe(true)
  })

  test('stops following the popup once disconnected', async () => {
    popup.removeAttribute('data-controller')
    await tick()
    topicChange({ topicId: 11, isInbox: true })
    await tick()

    expect(chip().hidden).toBe(true)
    expect(global.fetch).not.toHaveBeenCalled()
  })

  test('hides the count when nothing waits or the count cannot be read', async () => {
    count = 0
    await enterInbox()
    expect(target('count').hidden).toBe(true)

    global.fetch = jest.fn(async () => ({ ok: false }))
    topicChange({ isInbox: true })
    await tick()
    global.fetch = jest.fn(async () => { throw new Error('offline') })
    topicChange({ isInbox: true })
    await tick()
    expect(target('count').textContent).toBe('')
  })

  test('the chip toggles the pane and loads the waiting list', async () => {
    await enterInbox()
    chip().click()

    expect(pane().hidden).toBe(false)
    expect(popup.classList.contains('attention-active')).toBe(true)
    expect(chip().getAttribute('aria-pressed')).toBe('true')
    expect(list().getAttribute('src')).toBe('/inbox_attentions?state=all')

    chip().click()
    expect(pane().hidden).toBe(true)
    expect(popup.classList.contains('attention-active')).toBe(false)
    expect(chip().getAttribute('aria-pressed')).toBe('false')
  })

  test('sort applies only to pending and survives state and kind changes', async () => {
    await enterInbox()
    chip().click()
    const sort = target('sort')
    sort.value = 'newest'
    sort.dispatchEvent(new Event('change'))
    expect(list().getAttribute('src')).toBe('/inbox_attentions?state=all&sort=newest')
    target('kind').value = 'approval'
    target('kind').dispatchEvent(new Event('change'))
    for (const state of ['snoozed', 'done']) {
      q(`[data-state="${state}"]`).click()
      expect(sort.hidden).toBe(true)
      expect(list().getAttribute('src')).toBe(`/inbox_attentions?state=${state}&kind=approval`)
    }
    q('[data-state="pending"]').click()
    expect(sort.hidden).toBe(false)
    expect(list().getAttribute('src')).toBe('/inbox_attentions?state=pending&sort=newest&kind=approval')
    sort.value = 'oldest'
    sort.dispatchEvent(new Event('change'))
    expect(list().getAttribute('src')).toBe('/inbox_attentions?state=pending&kind=approval')
  })

  test('filters combine state and kind and reload an unchanged list', async () => {
    await enterInbox()
    chip().click()

    q('[data-state="done"]').click()
    expect(q('[data-state="done"]').getAttribute('aria-pressed')).toBe('true')
    expect(q('[data-state="pending"]').getAttribute('aria-pressed')).toBe('false')
    target('kind').value = 'approval'
    target('kind').dispatchEvent(new Event('change'))
    expect(list().getAttribute('src')).toBe('/inbox_attentions?state=done&kind=approval')

    q('[data-state="done"]').click()
    expect(list().reload).toHaveBeenCalledTimes(1)
  })

  test('opening the inbox resets history filters to all pending requests', async () => {
    await enterInbox()
    chip().click()
    q('[data-state="done"]').click()
    target('kind').value = 'approval'
    fire('comments-popup:closed')
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened')
    await tick()
    expect(target('kind').value).toBe('')
    expect(list().getAttribute('src')).toBe('/inbox_attentions?state=all')
  })

  test.each(['11', '12', ''])('a restored inbox selection (%s) wins over pending items', async (topicId) => {
    inboxClick(document.querySelector('.inbox-menu-btn'))
    topicChange({ topicId, isInbox: true })
    fire('comments-popup:opened')
    await tick()
    expect(pane().hidden).toBe(true)
    expect(target('count').textContent).toBe('2')
  })

  const reopenInbox = (topicId) => {
    fire('comments-popup:closed')
    inboxClick(document.querySelector('.inbox-menu-btn'))
    topicChange({ topicId, isInbox: true })
    fire('comments-popup:opened')
  }

  test.each(['11', '12', ''])('restores attention over %s until a chat is chosen', (topicId) => {
    topicChange({ topicId, isInbox: true })
    chip().click()
    reopenInbox(topicId)
    expect(pane().hidden).toBe(false)
    q('[data-id="11"]').click()
    reopenInbox('11')
    expect(pane().hidden).toBe(true)
  })

  const startOpening = (options = {}) => {
    const controller = application.getControllerForElementAndIdentifier(popup, 'comments--attention')
    controller.onChatWillOpen({ creativeId: '7', ...options })
  }

  test('paints the saved chip before topics arrive and loads the confirmed selection once', () => {
    topicChange({ topicId: '12', isInbox: true })
    chip().click()
    fire('comments-popup:closed')
    startOpening()
    expect(chip().getAttribute('aria-pressed')).toBe('true')
    expect(popup.classList.contains('attention-active')).toBe(true)
    expect(list().reload).not.toHaveBeenCalled()
    topicChange({ topicId: '12', isInbox: true, restoring: true })
    fire('comments-popup:opened', { restoreSelection: true })
    expect(pane().hidden).toBe(false)
    expect(list().reload).toHaveBeenCalledTimes(1)
  })

  test('a changed server preference supersedes the temporary chip selection', () => {
    topicChange({ topicId: '12', isInbox: true })
    chip().click()
    fire('comments-popup:closed')
    startOpening()
    topicChange({ topicId: '11', isInbox: true, restoring: true })
    fire('comments-popup:opened', { restoreSelection: true })
    expect(chip().classList.contains('active')).toBe(false)
    expect(popup.classList.contains('attention-active')).toBe(false)
    expect(list().reload).not.toHaveBeenCalled()
  })

  test.each([{ creativeId: '8' }, { highlightId: '42' }, { topicId: '12' }])(
    'does not preview attention for another creative or direct link %j', (options) => {
      startOpening()
      expect(chip().classList.contains('active')).toBe(false)
      topicChange({ topicId: '12', isInbox: true })
      chip().click()
      fire('comments-popup:closed')
      startOpening()
      startOpening(options)
      expect(chip().classList.contains('active')).toBe(false)
    }
  )

  test('restores attention after reconnecting and clears it on a second click', async () => {
    topicChange({ topicId: '12', isInbox: true })
    chip().click()
    fire('comments-popup:closed')
    popup.removeAttribute('data-controller')
    await tick()
    popup.dataset.controller = 'comments--attention'
    await tick()
    reopenInbox('12')
    expect(pane().hidden).toBe(false)
    chip().click()
    reopenInbox('12')
    expect(pane().hidden).toBe(true)
  })

  test('restores the selected pane on reload and history navigation without a menu click', () => {
    topicChange({ topicId: '12', isInbox: true })
    chip().click()
    fire('comments-popup:closed')
    fire('comments-popup:opened', { restoreSelection: false })
    expect(pane().hidden).toBe(true)
    fire('comments-popup:opened', { restoreSelection: true })
    expect(pane().hidden).toBe(false)
    topicChange({ topicId: '11', isInbox: true, restoring: true })
    expect(pane().hidden).toBe(false)
    reopenInbox('11')
    expect(pane().hidden).toBe(false)
    topicChange({ topicId: '11', isInbox: true, userInitiated: true })
    expect(pane().hidden).toBe(true)
    reopenInbox('11')
    expect(pane().hidden).toBe(true)
  })

  test('unavailable storage does not prevent restoring a chat', () => {
    const read = jest.spyOn(Storage.prototype, 'getItem').mockImplementation(() => { throw new Error('blocked') })
    reopenInbox('12')
    read.mockRestore()
    expect(pane().hidden).toBe(true)
  })

  test('a saved attention choice respects direct links and a changed preference', () => {
    topicChange({ topicId: '12', isInbox: true })
    chip().click()
    fire('comments-popup:closed')
    inboxClick(document.createElement('button'))
    fire('comments-popup:opened')
    expect(pane().hidden).toBe(true)
    reopenInbox('11')
    expect(pane().hidden).toBe(true)
  })

  test('toggling off attention restores the chat even with storage disabled', () => {
    const storage = jest.spyOn(Storage.prototype, 'setItem').mockImplementation(() => { throw new Error('blocked') })
    topicChange({ topicId: '12', isInbox: true })
    chip().click()
    reopenInbox('12')
    expect(pane().hidden).toBe(false)
    chip().click()
    reopenInbox('12')
    expect(pane().hidden).toBe(true)
    storage.mockRestore()
  })

  test('selecting a topic after opening the inbox keeps the conversation visible', async () => {
    await enterInbox()
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened')
    q('[data-id="12"]').click()
    await tick()
    expect(pane().hidden).toBe(true)
  })

  test('uses the attention topic and removes a settled row without a reload', async () => {
    topicChange({ topicId: 11, isInbox: true, attentionTopicId: 99, attentionCount: 4 })
    chip().click()
    expect(list().getAttribute('src')).toBe('/creatives/7/comments?state=all&topic_id=99')
    expect(global.fetch).not.toHaveBeenCalled()
    expect(target('count').textContent).toBe('4')
    frameLoad('<div class="attention-item" data-attention-id="1"></div><div class="attention-item"></div>')
    const stream = document.createElement('turbo-stream')
    stream.setAttribute('target', 'desktop-inbox-attention-badge')
    stream.innerHTML = '<template><span data-count="3" data-changed-id="1" data-changed-state="done"></span></template>'
    document.body.appendChild(stream)
    stream.dispatchEvent(new CustomEvent('turbo:before-stream-render', { bubbles: true }))
    expect(list().querySelectorAll('.attention-item')).toHaveLength(1)
    expect(list().reload).not.toHaveBeenCalled()
  })

  test('formats the next page during insertion without resetting the list', async () => {
    await enterInbox()
    chip().click()
    frameLoad(ROWS(5))
    const next = document.createElement('turbo-frame')
    list().append(next)
    list().scrollTop = 180
    frameLoad(ROWS(2), next)

    expect(renderMarkdownInContainer).toHaveBeenLastCalledWith(next)
    expect(list().scrollTop).toBe(180)
    expect(target('count').textContent).toBe('5')
  })

  test('a loaded list renders markdown and updates the counts', async () => {
    await enterInbox()
    chip().click()
    frameLoad(ROWS(5))

    expect(renderMarkdownInContainer).toHaveBeenCalledWith(list())
    expect(target('count').textContent).toBe('5')

    frameLoad('<p>no count</p>')
    expect(target('count').textContent).toBe('5')
  })

  test('opening the inbox from its button enters the pane when something waits', async () => {
    await enterInbox()
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened')
    await tick()
    expect(pane().hidden).toBe(false)

    fire('comments-popup:closed')
    expect(pane().hidden).toBe(true)

    fire('comments-popup:opened')
    await tick()
    expect(pane().hidden).toBe(true)
  })

  test('keeps the default pane on a subsequent page reload', async () => {
    await enterInbox()
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened', { restoreSelection: true })
    fire('comments-popup:closed')
    await enterInbox()
    fire('comments-popup:opened', { restoreSelection: true })
    expect(pane().hidden).toBe(false)
  })

  test('defaults to attention even when empty, only for the inbox button', async () => {
    await enterInbox()
    inboxClick(document.createElement('button'))
    fire('comments-popup:opened')
    await tick()
    expect(pane().hidden).toBe(true)

    count = 0
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened')
    await tick()
    expect(pane().hidden).toBe(false)

    topicChange({ topicId: 11, isInbox: false })
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened')
    await tick()
    expect(pane().hidden).toBe(true)
  })

  test('suspends pending and live reads until the same conversation is revealed', async () => {
    const { default: CommentReadTracker } = await import('../comment_read_tracker')
    const request = jest.fn().mockResolvedValue({ ok: true })
    const chat = { element: popup, creativeId: '7', currentTopicId: '11', allNewerLoaded: true }
    const tracker = new CommentReadTracker(chat, { request })
    chat.getCommentReadTracker = () => tracker
    chat.markCommentsRead = () => tracker.markCommentsRead()
    const attention = application.getControllerForElementAndIdentifier(popup, 'comments--attention')
    jest.spyOn(attention, 'chatList', 'get').mockReturnValue(chat)
    await enterInbox()
    chat.markCommentsRead()
    chip().click()
    tracker.flushPendingRead()
    chat.markCommentsRead()
    tracker.flushPendingRead()
    expect(request).not.toHaveBeenCalled()

    chip().click()
    tracker.flushPendingRead()
    expect(request).toHaveBeenCalledTimes(1)
    chip().click()
    q('#comment-topics [data-id="12"]').click()
    tracker.flushPendingRead()
    expect(request).toHaveBeenCalledTimes(1)
    chip().click()
    fire('comments-popup:closed')
    tracker.flushPendingRead()
    expect(request).toHaveBeenCalledTimes(1)
  })

  test('choosing Main under the default pane records an explicit selection', async () => {
    await enterInbox()
    const selectTopic = jest.fn()
    const lookup = application.getControllerForElementAndIdentifier.bind(application)
    jest.spyOn(application, 'getControllerForElementAndIdentifier').mockImplementation((el, name) =>
      name === 'comments--topics' ? { selectTopic } : lookup(el, name))
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened')
    q('[data-id="11"]').click()
    expect(selectTopic).toHaveBeenCalledWith('11', { userInitiated: true })
    expect(pane().hidden).toBe(true)
  })

  test('a topic chip closes the pane; the selected one does not act twice', async () => {
    await enterInbox()
    const selected = jest.fn()
    q('#comment-topics [data-id="11"]').addEventListener('click', selected)
    q('#comment-topics [data-id="11"]').click()
    expect(selected).toHaveBeenCalledTimes(1)

    chip().click()
    q('#comment-topics [data-id="11"]').click()
    expect(pane().hidden).toBe(true)
    expect(selected).toHaveBeenCalledTimes(1)

    chip().click()
    const other = jest.fn()
    q('#comment-topics [data-id="12"]').addEventListener('click', other)
    q('#comment-topics [data-id="12"]').click()
    expect(other).toHaveBeenCalledTimes(1)
    expect(pane().hidden).toBe(true)

    chip().click()
    pane().click()
    expect(pane().hidden).toBe(false)
  })

  test.each([
    ['11', true],
    ['12', true],
    ['12', undefined],
  ])('reports the visible conversation after selecting topic %s (userInitiated=%s)', async (topicId, userInitiated) => {
    await enterInbox()
    chip().click()
    const controller = application.getControllerForElementAndIdentifier(popup, 'comments--attention')
    const reported = []
    jest.spyOn(controller, 'presence', 'get').mockReturnValue({
      reportViewingTopic: () => reported.push(popup.classList.contains('attention-active') ? 'attention' : controller.topicId),
    })
    const markCommentsRead = jest.fn()
    jest.spyOn(controller, 'chatList', 'get').mockReturnValue({ allNewerLoaded: true, markCommentsRead })

    topicChange({ topicId, isInbox: true, userInitiated })

    expect(reported).toEqual([topicId])
    expect(markCommentsRead).toHaveBeenCalledTimes(topicId === '11' ? 1 : 0)
  })

  test('a topic change to another topic closes the pane, a repeat does not', async () => {
    await enterInbox()
    chip().click()
    topicChange({ topicId: 11, isInbox: true })
    expect(pane().hidden).toBe(false)

    topicChange({ topicId: 12, isInbox: true })
    expect(pane().hidden).toBe(true)
  })

  test('a streamed badge replacement updates the count and refreshes an open list', async () => {
    const stream = (target, count) => {
      const element = document.createElement('turbo-stream')
      element.setAttribute('target', target)
      element.innerHTML = count === null ? '' : `<template><span data-count="${count}"></span></template>`
      document.body.appendChild(element)
      element.dispatchEvent(new CustomEvent('turbo:before-stream-render', { bubbles: true }))
    }

    stream('desktop-inbox-attention-badge', 9)
    expect(target('count').textContent).toBe('')

    await enterInbox()
    stream('desktop-inbox-badge', 7)
    expect(target('count').textContent).toBe('2')
    stream('desktop-inbox-attention-badge', 4)
    expect(target('count').textContent).toBe('4')
    expect(list().reload).not.toHaveBeenCalled()
    stream('desktop-inbox-attention-badge', null)
    expect(target('count').textContent).toBe('4')

    chip().click()
    jest.useFakeTimers()
    stream('desktop-inbox-attention-badge', 5)
    stream('desktop-inbox-attention-badge', 3)
    expect(list().reload).not.toHaveBeenCalled()
    jest.advanceTimersByTime(150)
    jest.useRealTimers()
    expect(list().reload).toHaveBeenCalledTimes(1)

    useComposer()
    frameLoad(ROWS(3))
    list().querySelector('[data-attention-action="reply"]').click()
    stream('desktop-inbox-attention-badge', 2)
    expect(list().reload).toHaveBeenCalledTimes(1)
    expect(target('count').textContent).toBe('2')

    document.dispatchEvent(new CustomEvent('turbo:before-stream-render'))
    expect(target('count').textContent).toBe('2')
  })

  test('a notice arriving during a selection is shown once the selection is cleared', async () => {
    document.body.insertAdjacentHTML('beforeend', '<span id="desktop-inbox-badge" data-count="2"></span>')
    const badge = (count) => {
      const element = document.createElement('turbo-stream')
      element.setAttribute('target', 'desktop-inbox-badge')
      element.innerHTML = `<template><span data-count="${count}"></span></template>`
      document.body.appendChild(element)
      element.dispatchEvent(new CustomEvent('turbo:before-stream-render', { bubbles: true }))
    }
    const notices = `<button hidden data-attention-action="delete"><span></span></button>
      <div class="inbox-notice"><input class="comment-select-checkbox" type="checkbox" value="12">
      <input class="comment-select-checkbox" type="checkbox" value="13"></div>`
    const boxes = () => list().querySelectorAll('input')
    await enterInbox()
    chip().click()
    frameLoad(notices)
    jest.useFakeTimers()
    try {
      // Reading elsewhere only lowers the count: nothing to catch up on.
      boxes()[0].click()
      badge(1)
      boxes()[0].click()
      jest.advanceTimersByTime(150)
      expect(list().reload).not.toHaveBeenCalled()

      boxes()[0].click()
      boxes()[1].click()
      badge(3)
      boxes()[0].click()
      jest.advanceTimersByTime(150)
      expect(list().reload).not.toHaveBeenCalled()
      boxes()[1].click()
      jest.advanceTimersByTime(150)
      expect(list().reload).toHaveBeenCalledTimes(1)

      // The refreshed list has caught up.
      frameLoad(notices)
      boxes()[0].click()
      boxes()[0].click()
      jest.advanceTimersByTime(150)
      expect(list().reload).toHaveBeenCalledTimes(1)
    } finally {
      jest.useRealTimers()
    }
  })

  test('a notice arriving during a reply is shown once the reply ends', async () => {
    document.body.insertAdjacentHTML('beforeend', '<span id="desktop-inbox-badge" data-count="2"></span>')
    const badge = (count) => {
      const element = document.createElement('turbo-stream')
      element.setAttribute('target', 'desktop-inbox-badge')
      element.innerHTML = `<template><span data-count="${count}"></span></template>`
      document.body.appendChild(element)
      element.dispatchEvent(new CustomEvent('turbo:before-stream-render', { bubbles: true }))
    }
    const rows = `<button hidden data-attention-action="delete"><span></span></button>
      <div class="inbox-notice"><input class="comment-select-checkbox" type="checkbox" value="12">
      <button data-attention-action="reply" data-alarm-id="41" data-topic-id="12">Reply</button></div>`
    const reply = () => list().querySelector('[data-attention-action="reply"]').click()
    const settle = () => jest.advanceTimersByTime(150)
    useComposer()
    endAttentionReply.mockImplementation(() => fire('comments--form:attention-reply-ended', { sent: false }))
    await enterInbox()
    chip().click()
    frameLoad(rows)
    jest.useFakeTimers()
    try {
      // Cancelling with nothing new leaves the list alone.
      reply()
      document.body.click()
      settle()
      expect(list().reload).not.toHaveBeenCalled()

      reply()
      badge(3)
      settle()
      expect(list().reload).not.toHaveBeenCalled()
      document.body.click()
      settle()
      expect(list().reload).toHaveBeenCalledTimes(1)

      // The click that cancels the reply may also select a notice.
      frameLoad(rows)
      reply()
      badge(4)
      settle()
      list().querySelector('input').click()
      settle()
      expect(list().reload).toHaveBeenCalledTimes(1)
      list().querySelector('input').click()
      settle()
      expect(list().reload).toHaveBeenCalledTimes(2)

      // Loading the list by hand already catches up.
      frameLoad(rows)
      reply()
      badge(5)
      settle()
      target('sort').dispatchEvent(new Event('change', { bubbles: true }))
      expect(list().reload).toHaveBeenCalledTimes(3)
      settle()
      expect(list().reload).toHaveBeenCalledTimes(3)
    } finally {
      jest.useRealTimers()
    }
  })

  test('read all only advances the displayed notice topic to its rendered watermark', async () => {
    await enterInbox()
    chip().click()
    frameLoad('<button data-attention-action="read" data-topic-id="12" data-last-id="93">Read</button>')
    list().querySelector('button').click()
    await tick()
    expect(csrfFetch).toHaveBeenCalledWith('/comment_read_pointers/update', expect.objectContaining({
      method: 'POST',
      body: JSON.stringify({ creative_id: '7', topic_watermarks: { 12: '93' } }),
    }))
    expect(list().reload).toHaveBeenCalledTimes(1)
  })

  test('decide posts and update patches, then the list reloads', async () => {
    await enterInbox()
    chip().click()
    frameLoad(ROWS(2))

    list().querySelector('[data-attention-action="decide"]').click()
    await tick()
    expect(csrfFetch).toHaveBeenLastCalledWith('/creatives/3/comments/5/approve', expect.objectContaining({ method: 'POST', body: JSON.stringify({ reason: 'Ready' }) }))
    expect(list().reload).toHaveBeenCalledTimes(1)

    list().querySelector('[data-attention-action="update"]').click()
    await tick()
    expect(csrfFetch).toHaveBeenLastCalledWith('/inbox_attentions/1/resolve', expect.objectContaining({ method: 'PATCH' }))
    expect(list().querySelector('[data-attention-action="update"]').disabled).toBe(false)

    list().querySelector('.plain').click()
    expect(csrfFetch).toHaveBeenCalledTimes(2)
  })

  // The composer accepts a reply unless told otherwise, and announces its end.
  const useComposer = (accepts = true) => {
    beginAttentionReply.mockReturnValue(accepts)
    endAttentionReply.mockImplementation(() => fire('comments--form:attention-reply-ended', { sent: false }))
  }
  const replyButton = () => list().querySelector('[data-attention-action="reply"]')

  test('reply is written in the chat composer, addressed to the row notification', async () => {
    useComposer()
    await enterInbox()
    chip().click()
    frameLoad(ROWS(2))

    replyButton().click()
    expect(beginAttentionReply).toHaveBeenCalledWith(null, {
      alarmId: '41', topicId: '12', label: '↩ Astra · Nine or three?', placeholder: 'Answer here',
    })
    expect(popup.classList.contains('attention-replying')).toBe(true)

    popup.dispatchEvent(new CustomEvent('comments--form:attention-reply-ended'))
    expect(popup.classList.contains('attention-replying')).toBe(false)
    expect(endAttentionReply).not.toHaveBeenCalled()
    expect(list().reload).not.toHaveBeenCalled()

    replyButton().click()
    fire('comments--form:attention-reply-ended', { sent: true })
    expect(popup.classList.contains('attention-replying')).toBe(false)
    expect(list().reload).toHaveBeenCalledTimes(1)
  })

  test('only a click outside the composer ends a reply', async () => {
    useComposer()
    await enterInbox()
    chip().click()
    frameLoad(ROWS(2))
    popup.insertAdjacentHTML('beforeend', '<form id="new-comment-form"><textarea></textarea></form>')
    replyButton().click()

    q('#new-comment-form textarea').click()
    expect(popup.classList.contains('attention-replying')).toBe(true)
    q('.plain').click()
    expect(popup.classList.contains('attention-replying')).toBe(false)
    expect(endAttentionReply).toHaveBeenCalledTimes(1)
  })

  test.each([
    ['a mention or command menu', '<div class="common-popup"><button class="hit"></button></div>'],
    ['a dialog', '<dialog class="modal-dialog"><button class="hit"></button></dialog>'],
    ['a dialog backdrop', '<div class="modal-dialog-overlay hit"></div>'],
  ])('a click on %s keeps the reply', async (_name, html) => {
    useComposer()
    await enterInbox()
    chip().click()
    frameLoad(ROWS(2))
    replyButton().click()
    // The composer's popups are rendered outside its form.
    document.body.insertAdjacentHTML('beforeend', html)

    document.querySelector('.hit').click()
    expect(popup.classList.contains('attention-replying')).toBe(true)
    expect(endAttentionReply).not.toHaveBeenCalled()
  })

  test('an edited notice reloads the list only while the pane is open', async () => {
    await enterInbox()
    fire('comments--form:notice-updated')
    expect(list().reload).not.toHaveBeenCalled()
    chip().click()
    fire('comments--form:notice-updated')
    expect(list().reload).toHaveBeenCalledTimes(1)
  })

  test('leaving the pane hands the composer back', async () => {
    useComposer()
    await enterInbox()
    chip().click()
    frameLoad(ROWS(2))
    replyButton().click()

    chip().click()
    expect(endAttentionReply).toHaveBeenCalledTimes(1)
    expect(popup.classList.contains('attention-replying')).toBe(false)
  })

  test('reply does not start when the composer refuses', async () => {
    useComposer(false)
    await enterInbox()
    chip().click()
    frameLoad('<div class="attention-item"><button data-attention-action="reply">Reply</button></div>')

    replyButton().click()
    expect(beginAttentionReply).toHaveBeenCalledWith(null, expect.objectContaining({ label: '↩  · ' }))
    expect(popup.classList.contains('attention-replying')).toBe(false)
  })

  test('a failed action reports the server message or the fallback', async () => {
    await enterInbox()
    chip().click()
    frameLoad(ROWS(2))
    const button = list().querySelector('[data-attention-action="update"]')

    csrfFetch.mockResolvedValue({ ok: false, json: async () => ({ error: 'Already decided' }) })
    button.click()
    await tick()
    expect(alertDialog).toHaveBeenLastCalledWith('Already decided')

    csrfFetch.mockResolvedValue({ ok: false, json: async () => ({}) })
    button.click()
    await tick()
    expect(alertDialog).toHaveBeenLastCalledWith('Failed.')

    csrfFetch.mockResolvedValue({ ok: false, json: async () => { throw new Error('not json') } })
    button.click()
    await tick()
    expect(alertDialog).toHaveBeenLastCalledWith('Failed.')

    csrfFetch.mockRejectedValue(new Error(''))
    button.click()
    await tick()
    expect(alertDialog).toHaveBeenLastCalledWith('Failed.')
    expect(list().reload).not.toHaveBeenCalled()
  })
})
