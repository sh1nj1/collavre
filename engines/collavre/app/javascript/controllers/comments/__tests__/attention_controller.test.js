/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'

const csrfFetch = jest.fn()
const renderMarkdownInContainer = jest.fn()
jest.unstable_mockModule('../../../lib/api/csrf_fetch', () => ({ default: csrfFetch }))
jest.unstable_mockModule('../../../lib/utils/markdown', () => ({ renderMarkdownInContainer }))

const { Application } = await import('@hotwired/stimulus')
const { default: AttentionController } = await import('../attention_controller')

const tick = () => new Promise((resolve) => setTimeout(resolve, 0))
const T = 'data-comments--attention-target'

const FIXTURE = `
  <div id="comments-popup" data-controller="comments--attention" data-creative-id="7"
       data-comments--attention-url-value="/inbox_attentions" data-comments--attention-inbox-id-value="7"
       data-comments--attention-failed-text-value="Failed.">
    <button class="topic-tag topic-attention" hidden ${T}="chip" data-action="click->comments--attention#toggle">
      <span ${T}="count" hidden></span></button>
    <div id="comment-topics">
      <span class="topic-tag active" data-id="11">Main</span>
      <span class="topic-tag" data-id="12">System</span>
    </div>
    <section hidden ${T}="pane">
      ${['pending', 'snoozed', 'done'].map((state) => `
        <button data-state="${state}" aria-pressed="${state === 'pending'}" ${T}="state"
                data-action="click->comments--attention#pickState">${state}
          ${state === 'pending' ? `<span ${T}="pendingCount"></span>` : ''}</button>`).join('')}
      <select ${T}="kind" data-action="change->comments--attention#load">
        <option value=""></option><option value="approval">Approval</option></select>
      <turbo-frame id="inbox-attention-list" ${T}="list"
                   data-action="turbo:frame-load->comments--attention#loaded click->comments--attention#act"></turbo-frame>
      <form hidden ${T}="reply" data-action="submit->comments--attention#sendReply">
        <span ${T}="replyQuote"></span>
        <button type="button" class="cancel" data-action="click->comments--attention#cancelReply">x</button>
        <textarea ${T}="replyInput"></textarea><button type="submit">Send</button>
      </form>
    </section>
  </div>
  <button class="inbox-menu-btn"></button>`

const ROWS = (count) => `
  <div class="attention-rows" data-attention-count="${count}">
    <div class="attention-item">
      <div class="comment-byline"><strong> Astra </strong></div>
      <div class="comment-content">Nine or three?</div>
      <button data-attention-action="decide" data-url="/creatives/3/comments/5/approve">Approve</button>
      <button data-attention-action="reply" data-url="/inbox_attentions/1/reply">Reply</button>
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
  const frameLoad = (html) => {
    list().innerHTML = html
    list().dispatchEvent(new CustomEvent('turbo:frame-load', { bubbles: true }))
  }
  const enterInbox = async () => {
    topicChange({ topicId: 11, isInbox: true })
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
    window.alert = jest.fn()
    document.body.innerHTML = FIXTURE
    popup = document.getElementById('comments-popup')
    list().reload = jest.fn()
    application = Application.start()
    application.register('comments--attention', AttentionController)
    await tick()
  })

  afterEach(() => {
    application.stop()
    document.body.innerHTML = ''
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
    expect(list().getAttribute('src')).toBe('/inbox_attentions?state=pending')

    chip().click()
    expect(pane().hidden).toBe(true)
    expect(popup.classList.contains('attention-active')).toBe(false)
    expect(chip().getAttribute('aria-pressed')).toBe('false')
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
    expect(list().getAttribute('src')).toBe('/inbox_attentions?state=pending')
  })

  test('closing before the count arrives cancels automatic entry', async () => {
    await enterInbox()
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened')
    fire('comments-popup:closed')
    await tick()
    expect(pane().hidden).toBe(true)
  })

  test('selecting a topic while the inbox count loads keeps the conversation visible', async () => {
    await enterInbox()
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened')
    q('[data-id="12"]').click()
    await tick()
    expect(pane().hidden).toBe(true)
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

  test('does not enter the pane for other openings or an empty list', async () => {
    await enterInbox()
    inboxClick(document.createElement('button'))
    fire('comments-popup:opened')
    await tick()
    expect(pane().hidden).toBe(true)

    count = 0
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened')
    await tick()
    expect(pane().hidden).toBe(true)

    topicChange({ topicId: 11, isInbox: false })
    inboxClick(document.querySelector('.inbox-menu-btn'))
    fire('comments-popup:opened')
    await tick()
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
    stream('desktop-inbox-attention-badge', 3)
    expect(list().reload).toHaveBeenCalledTimes(1)

    frameLoad(ROWS(3))
    list().querySelector('[data-attention-action="reply"]').click()
    stream('desktop-inbox-attention-badge', 2)
    expect(list().reload).toHaveBeenCalledTimes(1)
    expect(target('count').textContent).toBe('2')

    document.dispatchEvent(new CustomEvent('turbo:before-stream-render'))
    expect(target('count').textContent).toBe('2')
  })

  test('decide posts and update patches, then the list reloads', async () => {
    await enterInbox()
    chip().click()
    frameLoad(ROWS(2))

    list().querySelector('[data-attention-action="decide"]').click()
    await tick()
    expect(csrfFetch).toHaveBeenLastCalledWith('/creatives/3/comments/5/approve', expect.objectContaining({ method: 'POST' }))
    expect(list().reload).toHaveBeenCalledTimes(1)

    list().querySelector('[data-attention-action="update"]').click()
    await tick()
    expect(csrfFetch).toHaveBeenLastCalledWith('/inbox_attentions/1/resolve', expect.objectContaining({ method: 'PATCH' }))
    expect(list().querySelector('[data-attention-action="update"]').disabled).toBe(false)

    list().querySelector('.plain').click()
    expect(csrfFetch).toHaveBeenCalledTimes(2)
  })

  test('reply opens the composer, sends the answer and can be cancelled', async () => {
    await enterInbox()
    chip().click()
    frameLoad(ROWS(2))
    const form = target('reply')

    form.dispatchEvent(new Event('submit', { cancelable: true }))
    expect(csrfFetch).not.toHaveBeenCalled()

    list().querySelector('[data-attention-action="reply"]').click()
    expect(form.hidden).toBe(false)
    expect(target('replyQuote').textContent).toBe('↩ Astra · Nine or three?')

    form.dispatchEvent(new Event('submit', { cancelable: true }))
    expect(csrfFetch).not.toHaveBeenCalled()

    target('replyInput').value = ' Nine '
    form.dispatchEvent(new Event('submit', { cancelable: true }))
    await tick()
    expect(csrfFetch).toHaveBeenCalledWith('/inbox_attentions/1/reply',
      expect.objectContaining({ method: 'POST', body: JSON.stringify({ content: 'Nine' }) }))
    expect(form.hidden).toBe(true)
    expect(target('replyInput').value).toBe('')

    list().querySelector('[data-attention-action="reply"]').click()
    q('.cancel').click()
    expect(form.hidden).toBe(true)
  })

  test('reply quotes a row without byline or content', async () => {
    await enterInbox()
    chip().click()
    frameLoad('<div class="attention-item"><button data-attention-action="reply" data-url="/r">Reply</button></div>')

    list().querySelector('[data-attention-action="reply"]').click()
    expect(target('replyQuote').textContent).toBe('↩  · ')
  })

  test('a failed action reports the server message or the fallback', async () => {
    await enterInbox()
    chip().click()
    frameLoad(ROWS(2))
    const button = list().querySelector('[data-attention-action="update"]')

    csrfFetch.mockResolvedValue({ ok: false, json: async () => ({ error: 'Already decided' }) })
    button.click()
    await tick()
    expect(window.alert).toHaveBeenLastCalledWith('Already decided')

    csrfFetch.mockResolvedValue({ ok: false, json: async () => ({}) })
    button.click()
    await tick()
    expect(window.alert).toHaveBeenLastCalledWith('Failed.')

    csrfFetch.mockResolvedValue({ ok: false, json: async () => { throw new Error('not json') } })
    button.click()
    await tick()
    expect(window.alert).toHaveBeenLastCalledWith('Failed.')

    csrfFetch.mockRejectedValue(new Error(''))
    button.click()
    await tick()
    expect(window.alert).toHaveBeenLastCalledWith('Failed.')
    expect(list().reload).not.toHaveBeenCalled()
  })
})
