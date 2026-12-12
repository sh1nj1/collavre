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
            <button data-comments--topics-target="topicListButton" aria-expanded="false"></button>
            <div data-comments--topics-target="anchorPanel" hidden></div>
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
                { id: 5, name: 'Item two', parent_topic_id: 1, anchor_comment_id: 9 },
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

    test('selecting a topic unfolds its sub-topics and selecting another folds them', () => {
        controller.selectTopic('1')
        expect(chip(5).classList.contains('topic-sub-collapsed')).toBe(false)

        controller.selectTopic('2')
        expect(chip(5).classList.contains('topic-sub-collapsed')).toBe(true)
    })

    test('opening a sub-topic pins its original and leaving it removes the pin', async () => {
        controller.selectTopic('5')
        await flush()

        expect(global.fetch.mock.calls[0][0]).toBe('/creatives/42/sub_topics/5')
        expect(controller.anchorPanelTarget.hidden).toBe(false)
        expect(controller.anchorPanelTarget.textContent).toBe('Original')

        controller.selectTopic('1')
        await flush()
        expect(controller.anchorPanelTarget.hidden).toBe(true)
    })

    test('closing the popup removes the pin', async () => {
        controller.selectTopic('5')
        await flush()

        controller.onPopupClosed()

        expect(controller.anchorPanelTarget.hidden).toBe(true)
    })

    test('the pinned original leads back to its message in the parent topic', () => {
        const select = jest.spyOn(controller, 'selectTopic')

        controller.openAnchorSource({ currentTarget: { dataset: { topicId: '1', commentId: '' } } })

        expect(select).toHaveBeenCalledWith('1', { userInitiated: true })
    })

    test('the message button starts a sub-topic and opens it', async () => {
        document.head.innerHTML = '<meta name="csrf-token" content="token">'
        popup.insertAdjacentHTML('beforeend',
            '<div class="comment-item" data-comment-id="9"><div class="comment-content">Body</div><button id="start"></button></div>')
        global.fetch = jest.fn().mockResolvedValue({
            ok: true, status: 201, headers: { get: () => null },
            json: () => Promise.resolve({ id: 6, name: 'New', parent_topic_id: 1 }),
            text: () => Promise.resolve(''),
        })

        await controller.startSubTopicFromMessage({ currentTarget: document.getElementById('start'), preventDefault() {} })

        expect(global.fetch.mock.calls[0][0]).toBe('/creatives/42/sub_topics')
        expect(String(controller.currentTopicId)).toBe('6')
        expect(chip(6).classList.contains('topic-sub')).toBe(true)
    })
})
