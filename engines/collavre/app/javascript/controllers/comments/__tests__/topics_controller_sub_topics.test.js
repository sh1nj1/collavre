/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'
import { Application } from '@hotwired/stimulus'
import TopicsController from '../topics_controller'

describe('TopicsController sub-topics', () => {
    let application, controller, popup

    beforeEach(() => {
        global.requestAnimationFrame = (fn) => { fn(); return 0 }
        global.fetch = jest.fn().mockResolvedValue({
            ok: true, status: 200, text: () => Promise.resolve('<div class="sub-topic-anchor">Original</div>'),
        })
        document.body.innerHTML = `
          <div id="comments-popup" data-controller="comments--topics" data-topic-main-text="All Messages">
            <div data-comments--topics-target="list"></div>
            <div data-comments--topics-target="subTopicCrumb" hidden></div>
            <button data-comments--topics-target="topicListButton" aria-expanded="false"></button>
          </div>
        `
        application = Application.start()
        application.register('comments--topics', TopicsController)
        return new Promise((resolve) => setTimeout(resolve, 0)).then(() => {
            popup = document.getElementById('comments-popup')
            controller = application.getControllerForElementAndIdentifier(popup, 'comments--topics')
            controller.creativeIdValue = '42'
            controller.topics = [
                { id: 1, name: 'Main' },
                { id: 2, name: 'Other' },
                { id: 5, name: 'Item two', parent_topic_id: 1 },
            ]
            controller.mainTopicId = '1'
            jest.spyOn(controller, 'debounceSaveLastTopic').mockImplementation(() => {})
            controller.renderTopics(controller.topics, true, true, true)
        })
    })

    afterEach(() => {
        document.body.innerHTML = ''
        application.stop()
        jest.restoreAllMocks()
    })

    const chip = (id) => controller.listTarget.querySelector(`.topic-tag[data-id="${id}"]`)
    const flush = () => new Promise((resolve) => setTimeout(resolve, 0))

    const crumb = () => popup.querySelector('[data-comments--topics-target="subTopicCrumb"]')

    test('a sub-topic has no chip: its topic\'s chip is lit and a breadcrumb leads back', async () => {
        expect(chip(5)).toBeNull()
        expect(chip(1).querySelector('.topic-sub-count').textContent).toBe('↳ 1')

        controller.selectTopic('5')
        expect(chip(1).classList.contains('active')).toBe(true)
        expect(chip(2).classList.contains('active')).toBe(false)
        expect(crumb().hidden).toBe(false)
        expect(crumb().querySelector('.sub-topic-crumb-name').textContent).toBe('↳ Item two')

        await flush()
        crumb().querySelector('.sub-topic-crumb-back').click()
        expect(String(controller.currentTopicId)).toBe('1')
        expect(chip(1).classList.contains('active')).toBe(true)
        expect(crumb().hidden).toBe(true)

        controller.selectTopic('2')
        expect(chip(1).classList.contains('active')).toBe(false)
        expect(chip(2).classList.contains('active')).toBe(true)

        controller.selectTopic('')
        expect(popup.querySelector('.topic-all-messages').classList.contains('active')).toBe(true)
        expect(chip(2).classList.contains('active')).toBe(false)
    })

    test('the badge of a chip lists its sub-topics without selecting the chip', async () => {
        const { default: TopicListController } = await import('../../topic_list_controller')
        application.register('topic-list', TopicListController)
        // The modal's controller connects before the frame that opens it.
        global.requestAnimationFrame = (fn) => setTimeout(fn, 0)
        controller.canManageTopics = true
        controller.selectTopic('2')
        await flush()

        chip(1).querySelector('.topic-sub-count').click()
        await flush()
        await flush()

        expect(String(controller.currentTopicId)).toBe('2')
        const modal = popup.querySelector('#sub-topic-list-modal')
        expect(modal.style.display).toBe('block')
        expect(chip(1).querySelector('.topic-sub-count').getAttribute('aria-expanded')).toBe('true')
        expect([...modal.querySelectorAll('.sub-topic-list-item')].map(el => el.textContent)).toEqual(['↳ Item two💬 0×'])

        modal.querySelector('.common-popup-item').click()
        expect(String(controller.currentTopicId)).toBe('5')
        expect(modal.style.display).toBe('none')
        expect(chip(1).querySelector('.topic-sub-count').getAttribute('aria-expanded')).toBe('false')
        // The main topic list button is not the one that closed.
        expect(popup.querySelector('[data-comments--topics-target="topicListButton"]').getAttribute('aria-expanded')).toBe('false')
    })

    test('opening the list re-fetches the counts its rows show', async () => {
        const { default: TopicListController } = await import('../../topic_list_controller')
        application.register('topic-list', TopicListController)
        global.requestAnimationFrame = (fn) => setTimeout(fn, 0)
        global.fetch = jest.fn().mockResolvedValue({
            ok: true,
            status: 200,
            json: () => Promise.resolve({
                topics: [{ id: 1, unread_count: 0 }, { id: 2, unread_count: 0 }, { id: 5, unread_count: 0, message_count: 3 }],
            }),
        })
        const refresh = jest.spyOn(controller, 'refreshUnreadCounts')

        chip(1).querySelector('.topic-sub-count').click()
        await flush()
        await flush()
        const row = () => popup.querySelector('#sub-topic-list-modal .sub-topic-list-item').textContent
        expect(row()).toContain('💬 0')

        await new Promise((resolve) => setTimeout(resolve, 300))
        await flush()

        expect(refresh).toHaveBeenCalledTimes(1)
        expect(row()).toContain('💬 3')
    })

    test('the other pointer events of the badge only arm the toggle guard', async () => {
        await flush()
        const badge = chip(1).querySelector('.topic-sub-count')
        for (const type of ['pointerdown', 'pointerup', 'pointercancel']) {
            const event = new Event(type, { bubbles: true })
            Object.assign(event, { button: 0, pointerId: 1, isPrimary: true })
            expect(() => badge.dispatchEvent(event)).not.toThrow()
        }
        expect(popup.querySelector('#sub-topic-list-modal')).toBeNull()
    })

    test('closing the main topic list still resets its button', () => {
        const button = popup.querySelector('[data-comments--topics-target="topicListButton"]')
        button.setAttribute('aria-expanded', 'true')
        popup.dispatchEvent(new CustomEvent('topic-list:close', { bubbles: true }))
        expect(button.getAttribute('aria-expanded')).toBe('false')
    })

    test('the selection menu starts a sub-topic and opens it once the topics are reloaded', async () => {
        document.head.innerHTML = '<meta name="csrf-token" content="token">'
        const created = { id: 7, name: 'Picked', parent_topic_id: 1 }
        global.fetch = jest.fn().mockResolvedValue({
            ok: true, status: 201, headers: { get: () => null },
            json: () => Promise.resolve(created), text: () => Promise.resolve(''),
        })
        jest.spyOn(controller, 'flushSaveLastTopic').mockResolvedValue()
        jest.spyOn(controller, 'loadTopics').mockImplementation(async () => {
            controller.topics = [...controller.topics, created]
            controller.renderTopics(controller.topics, true, true, true)
            controller.restoreSelection()
        })
        const changes = []
        popup.addEventListener('comments--topics:change', event => changes.push(event.detail.topicId))

        await controller.startSubTopic('9', 'Picked', { ranges: [] })

        expect(JSON.parse(global.fetch.mock.calls[0][1].body)).toEqual({ comment_id: '9', quote: 'Picked' })
        expect(controller.flushSaveLastTopic).toHaveBeenCalledWith('7')
        expect(String(controller.currentTopicId)).toBe('7')
        expect(chip(7)).toBeNull()
        expect(chip(1).classList.contains('active')).toBe(true)
        expect(chip(1).querySelector('.topic-sub-count').textContent).toBe('↳ 2')
        expect(crumb().querySelector('.sub-topic-crumb-name').textContent).toBe('↳ Picked')
        expect(changes[changes.length - 1]).toBe('7')
    })

    test('a quote topic is created under the passage name, quietly', async () => {
        const create = jest.spyOn(controller, 'createTopic').mockResolvedValue(true)

        expect(await controller.startTopicFromQuote('Some passage')).toBe(true)

        expect(create).toHaveBeenCalledWith('Some passage', { quiet: true })
    })
})
