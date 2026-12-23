/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { Application } from '@hotwired/stimulus'
import TopicSearchController from '../topic_search_controller'

const settle = async () => { for (let i = 0; i < 3; i++) await new Promise(resolve => setTimeout(resolve, 0)) }
const json = body => ({ ok: true, json: async () => body })
const originalFetch = global.fetch
let application, controller, list, input, topicAnswers

beforeEach(async () => {
  document.body.innerHTML = `<div id="search" data-controller="topic-search" style="display:none">
    <input data-topic-search-target="input"><button data-topic-search-target="close"></button>
    <ul data-topic-search-target="list"></ul></div>`
  topicAnswers = {}
  global.fetch = jest.fn((url, options) => {
    if (url.endsWith('/next_name')) return Promise.resolve(json({ name: 'Next' }))
    if (options?.method === 'POST') return Promise.resolve(json({ id: 9, name: 'Next' }))
    return new Promise(resolve => { topicAnswers[url.split('/')[2]] = resolve })
  })
  application = Application.start()
  application.register('topic-search', TopicSearchController)
  await settle()
  controller = application.getControllerForElementAndIdentifier(document.getElementById('search'), 'topic-search')
  list = controller.listTarget
  input = controller.inputTarget
})

afterEach(() => {
  application.stop()
  document.body.innerHTML = ''
  global.fetch = originalFetch
})

const open = (id, commentIds = null) => controller.openForCreative(id, new DOMRect(), jest.fn(), 'Main', commentIds)
const topics = name => json({ topics: [{ id: 1, name }] })

test('a slow answer for the creative opened before does not fill the list', async () => {
  open('A')
  controller.close()
  open('B')
  topicAnswers.B(topics('Of B'))
  await settle()
  topicAnswers.A(topics('Of A'))
  await settle()
  expect(list.textContent).toContain('#Of B')
  expect(list.textContent).not.toContain('#Of A')
})

test('a filter typed while the topics load is applied to them', async () => {
  open('A')
  input.value = 'plan'
  topicAnswers.A(json({ topics: [{ id: 1, name: 'Plan' }, { id: 2, name: 'Other' }] }))
  await settle()
  expect(list.textContent).toContain('#Plan')
  expect(list.textContent).not.toContain('#Other')
})

test('choosing "create and move" twice creates one topic', async () => {
  open('A', ['5'])
  const item = { isCreate: true, createName: 'Next' }
  controller.select(item)
  controller.select(item)
  await settle()
  const posts = () => fetch.mock.calls.filter(([, options]) => options?.method === 'POST')
  expect(posts()).toHaveLength(1)

  open('A', ['5'])
  controller.select(item)
  await settle()
  expect(posts()).toHaveLength(2)
})
