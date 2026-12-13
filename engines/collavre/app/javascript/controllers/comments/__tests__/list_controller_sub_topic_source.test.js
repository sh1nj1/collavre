/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { Application } from '@hotwired/stimulus'
import CommentsListController from '../list_controller'

// The message a sub-topic was started from lives in a pane beside the list
// (./sub_topic_source); the list controller asks the server for it, hands it
// over after each load and lets the pane go when it disconnects.
describe('CommentsListController sub-topic source pane', () => {
  let application

  const mount = async (html) => {
    document.body.innerHTML = html
    application = Application.start()
    application.register('comments--list', CommentsListController)
    await new Promise(resolve => setTimeout(resolve, 0))
    return application.getControllerForElementAndIdentifier(document.getElementById('comments-popup'), 'comments--list')
  }

  const WITH_PANE = `
    <div id="comments-popup" data-controller="comments--list">
      <div class="comments-split" data-comments--list-target="split">
        <section class="sub-topic-source" data-comments--list-target="sourcePane" hidden>
        <header class="sub-topic-source-header">
          <button type="button" class="sub-topic-source-toggle" data-collapse-label="Collapse" data-expand-label="Expand"></button>
          <span class="sub-topic-source-meta"></span>
          <span class="sub-topic-source-preview"></span>
          <span class="sub-topic-source-link"></span>
        </header>
        <div class="sub-topic-source-body"></div>
        </section>
        <div class="sub-topic-source-resizer"></div>
        <div id="comments-list" data-comments--list-target="list"></div>
      </div>
    </div>`
  const WITHOUT_PANE = `
    <div id="comments-popup" data-controller="comments--list">
      <div id="comments-list" data-comments--list-target="list"></div>
    </div>`
  const LIST_HTML = `
    <div class="comment-item sub-topic-reference" data-comment-id="7" data-topic-id="1"><div class="comment-content">Original</div></div>
    <div class="comment-item" data-comment-id="8" data-topic-id="5"><div class="comment-content">Reply</div></div>`

  const respondWith = (html) => {
    global.fetch = jest.fn().mockResolvedValue({
      ok: true, status: 200, headers: { get: () => null }, text: () => Promise.resolve(html),
    })
  }

  beforeEach(() => {
    document.head.innerHTML = '<meta name="csrf-token" content="token">'
  })

  afterEach(() => {
    application.stop()
    document.body.innerHTML = ''
    document.head.innerHTML = ''
    jest.restoreAllMocks()
  })

  test('asks for the referenced message and moves it from the loaded list into the pane', async () => {
    const controller = await mount(WITH_PANE)
    respondWith(LIST_HTML)
    controller.creativeId = '42'
    controller.currentTopicId = '5'

    await controller.loadInitialComments()

    const url = new URL(global.fetch.mock.calls[0][0], 'http://test.host')
    expect(url.searchParams.get('source_pane')).toBe('1')
    expect(url.searchParams.get('topic_id')).toBe('5')
    const pane = document.querySelector('.sub-topic-source')
    expect(pane.hidden).toBe(false)
    expect(pane.querySelector('.comment-item').dataset.commentId).toBe('7')
    expect([...controller.listTarget.querySelectorAll('.comment-item')].map(el => el.dataset.commentId)).toEqual(['8'])
  })

  test('closing the chat empties the pane, deleting the last reply does not', async () => {
    const controller = await mount(WITH_PANE)
    respondWith(LIST_HTML)
    controller.creativeId = '42'
    controller.currentTopicId = '5'
    await controller.loadInitialComments()
    const pane = document.querySelector('.sub-topic-source')

    controller.listTarget.querySelector('.comment-item').remove()
    await new Promise(resolve => setTimeout(resolve, 0))
    expect(pane.hidden).toBe(false)
    expect(pane.querySelector('.comment-item').dataset.commentId).toBe('7')

    controller.onPopupClosed()
    expect(pane.hidden).toBe(true)
    expect(pane.querySelector('.comment-item')).toBeNull()
  })

  test('the pane lets go of its message when the controller disconnects', async () => {
    const controller = await mount(WITH_PANE)
    const source = controller.subTopicSource
    const disconnect = jest.spyOn(source, 'disconnect')

    document.getElementById('comments-popup').remove()
    await new Promise(resolve => setTimeout(resolve, 0))

    expect(disconnect).toHaveBeenCalled()
  })

  test('a chat without the pane keeps the referenced message in its list', async () => {
    const controller = await mount(WITHOUT_PANE)
    respondWith(LIST_HTML)
    controller.creativeId = '42'
    controller.currentTopicId = '5'

    await controller.loadInitialComments()

    expect(controller.subTopicSource).toBeNull()
    expect(new URL(global.fetch.mock.calls[0][0], 'http://test.host').searchParams.has('source_pane')).toBe(false)
    expect(controller.listTarget.querySelectorAll('.comment-item').length).toBe(2)
  })
})
