/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { handleBadgeEvent, toggleSubTopicList, afterStripRender, handleSubTopicListClose } from '../sub_topic_list_popup'

const MAIN = { id: 1, name: 'Main' }
const SUB = { id: 5, name: 'Item two', parent_topic_id: 1, anchor_quote: 'Item two of the plan' }
const UNREAD = { id: 6, name: 'Item three', parent_topic_id: 1, unread_count: 2 }

function popupController(isOpen = false) {
    const popup = {
        open: isOpen,
        popup: { isOpen: () => popup.open },
        openForSubTopics: jest.fn(() => { popup.open = true }),
        updateSubTopics: jest.fn(),
        close: jest.fn(() => { popup.open = false }),
    }
    return popup
}

function controller({ popup = null, overrides = {} } = {}) {
    const element = document.createElement('div')
    document.body.appendChild(element)
    const listTarget = document.createElement('div')
    listTarget.innerHTML = `
        <span class="topic-tag" data-id="1"><button class="topic-sub-count" data-parent-topic-id="1" aria-expanded="false"></button></span>
        <span class="topic-tag" data-id="2"><button class="topic-sub-count" data-parent-topic-id="2" aria-expanded="false"></button></span>`
    element.appendChild(listTarget)
    return {
        element,
        listTarget,
        topics: [MAIN, SUB, UNREAD],
        currentTopicId: '5',
        canManageTopics: true,
        selectTopic: jest.fn(),
        application: { getControllerForElementAndIdentifier: jest.fn(() => popup) },
        ...overrides,
    }
}

const badge = (c, parentId) => c.listTarget.querySelector(`.topic-sub-count[data-parent-topic-id="${parentId}"]`)
const click = (c, parentId = 1) => ({ type: 'click', currentTarget: badge(c, parentId), stopPropagation: jest.fn() })
const modal = c => c.element.querySelector('#sub-topic-list-modal')

let frame
beforeEach(() => {
    global.CSS = { escape: value => value }
    global.requestAnimationFrame = jest.fn(callback => { frame = callback; return 1 })
})

afterEach(() => {
    document.body.innerHTML = ''
})

describe('opening the list', () => {
    test('creates the modal inside the chat and lists the sub-topics once its controller is connected', () => {
        const popup = popupController()
        const c = controller({ popup })
        c.element.dataset.subTopicSearchPlaceholderText = 'Find a sub-topic'
        c.element.dataset.subTopicMessageCountText = 'N %{count}'
        c.element.dataset.subTopicArchiveText = 'Stow'
        c.element.dataset.subTopicDeleteText = 'Remove'
        const event = click(c)

        toggleSubTopicList(c, event)

        expect(event.stopPropagation).toHaveBeenCalled()
        expect(modal(c).dataset.controller).toBe('topic-list')
        expect(modal(c).classList.contains('sub-topic-list-popup')).toBe(true)
        expect(modal(c).querySelector('input').placeholder).toBe('Find a sub-topic')
        expect(popup.openForSubTopics).not.toHaveBeenCalled()

        frame()
        const [data, anchor, onSelect, bounds] = popup.openForSubTopics.mock.calls[0]
        expect(data).toEqual({
            subTopics: [UNREAD, SUB],
            currentTopicId: '5',
            canManage: true,
            labels: { messageCount: 'N %{count}', archive: 'Stow', remove: 'Remove' },
        })
        expect(bounds).toBe(c.element)
        expect(badge(c, 1).getAttribute('aria-expanded')).toBe('true')
        expect(badge(c, 2).getAttribute('aria-expanded')).toBe('false')

        // Anchored on the chip as it is now, even after a re-render.
        const chip = badge(c, 1).closest('.topic-tag')
        chip.getBoundingClientRect = () => ({ top: 3, bottom: 9 })
        expect(anchor()).toEqual({ top: 3, bottom: 9 })
        c.listTarget.innerHTML = ''
        expect(anchor()).toBeNull()

        onSelect({ id: 5 })
        expect(c.selectTopic).toHaveBeenCalledWith(5, { userInitiated: true })
    })

    test('falls back to the default labels and does nothing when the controller never connects', () => {
        const c = controller()
        c.canManageTopics = undefined
        toggleSubTopicList(c, click(c))
        expect(modal(c).querySelector('input').placeholder).toBe('Search sub-topics...')
        expect(() => frame()).not.toThrow()

        const popup = popupController()
        c.application.getControllerForElementAndIdentifier.mockReturnValue(popup)
        toggleSubTopicList(c, click(c))
        expect(popup.openForSubTopics.mock.calls[0][0]).toMatchObject({
            canManage: false, labels: { messageCount: '%{count} messages', archive: 'Archive sub-topic', remove: 'Delete sub-topic' },
        })
    })

    test('reuses the modal for another topic\'s badge', () => {
        const popup = popupController()
        const c = controller({ popup })
        toggleSubTopicList(c, click(c))
        frame()
        global.requestAnimationFrame.mockClear()

        toggleSubTopicList(c, click(c, 2))

        expect(global.requestAnimationFrame).not.toHaveBeenCalled()
        expect(c.element.querySelectorAll('#sub-topic-list-modal').length).toBe(1)
        expect(popup.openForSubTopics).toHaveBeenCalledTimes(2)
        expect(popup.openForSubTopics.mock.calls[1][0].subTopics).toEqual([])
        expect(badge(c, 1).getAttribute('aria-expanded')).toBe('false')
        expect(badge(c, 2).getAttribute('aria-expanded')).toBe('true')
    })

    test('an existing modal whose controller is gone is left alone', () => {
        const popup = popupController()
        const c = controller({ popup })
        toggleSubTopicList(c, click(c))
        frame()
        c.application.getControllerForElementAndIdentifier.mockReturnValue(null)

        expect(() => toggleSubTopicList(c, click(c))).not.toThrow()
        expect(popup.openForSubTopics).toHaveBeenCalledTimes(1)
    })
})

describe('badge events', () => {
    const pointer = (c, type, overrides = {}) => ({
        type, button: 0, isPrimary: true, pointerId: 7, clientX: 1, clientY: 1,
        currentTarget: Object.assign(badge(c, 1), { getBoundingClientRect: () => ({ left: 0, right: 5, top: 0, bottom: 5 }) }),
        stopPropagation: jest.fn(), ...overrides,
    })

    test('the press that closes the open list swallows the click that follows it', () => {
        const popup = popupController()
        const c = controller({ popup })
        // Only an event that opens the list reports it, so the counts are
        // re-fetched once per opening.
        expect(handleBadgeEvent(c, pointer(c, 'click'))).toBe(true)
        frame()
        expect(popup.openForSubTopics).toHaveBeenCalledTimes(1)

        expect(handleBadgeEvent(c, pointer(c, 'pointerdown'))).toBe(false)
        expect(handleBadgeEvent(c, pointer(c, 'pointerup'))).toBe(false)
        expect(handleBadgeEvent(c, pointer(c, 'click'))).toBe(false)
        expect(popup.openForSubTopics).toHaveBeenCalledTimes(1)

        // The guard is spent: the next click opens the list again.
        expect(handleBadgeEvent(c, pointer(c, 'click'))).toBe(true)
        expect(popup.openForSubTopics).toHaveBeenCalledTimes(2)
    })

    test('a press on another topic\'s badge, or with the list closed, lets its click through', () => {
        const popup = popupController()
        const c = controller({ popup })
        handleBadgeEvent(c, pointer(c, 'pointerdown'))
        handleBadgeEvent(c, pointer(c, 'click'))
        frame()
        expect(popup.openForSubTopics).toHaveBeenCalledTimes(1)

        const other = { currentTarget: badge(c, 2) }
        handleBadgeEvent(c, pointer(c, 'pointerdown', other))
        handleBadgeEvent(c, pointer(c, 'click', other))
        expect(popup.openForSubTopics).toHaveBeenCalledTimes(2)
    })

    test('a cancelled press does not swallow a later click', () => {
        const popup = popupController()
        const c = controller({ popup })
        handleBadgeEvent(c, pointer(c, 'click'))
        frame()

        handleBadgeEvent(c, pointer(c, 'pointerdown'))
        expect(handleBadgeEvent(c, pointer(c, 'pointercancel'))).toBe(false)
        handleBadgeEvent(c, pointer(c, 'click'))
        expect(popup.openForSubTopics).toHaveBeenCalledTimes(2)
    })
})

describe('afterStripRender', () => {
    function withCrumb(c) {
        c.subTopicCrumbTarget = document.createElement('div')
        c.hasSubTopicCrumbTarget = true
        return c
    }

    test('renders the breadcrumb even when no list is open', () => {
        const c = withCrumb(controller())
        afterStripRender(c)
        expect(c.subTopicCrumbTarget.hidden).toBe(false)

        const closed = popupController()
        const d = withCrumb(controller({ popup: closed }))
        toggleSubTopicList(d, click(d))
        frame()
        closed.open = false
        afterStripRender(d)
        expect(closed.updateSubTopics).not.toHaveBeenCalled()
    })

    test('an open list follows the topics and keeps its badge marked', () => {
        const popup = popupController()
        const c = controller({ popup })
        toggleSubTopicList(c, click(c))
        frame()
        c.topics = [MAIN, SUB]
        badge(c, 1).setAttribute('aria-expanded', 'false')

        afterStripRender(c)

        expect(popup.updateSubTopics.mock.calls[0][0].subTopics).toEqual([SUB])
        expect(badge(c, 1).getAttribute('aria-expanded')).toBe('true')
        expect(popup.close).not.toHaveBeenCalled()
    })

    test('an open list closes once its topic has no sub-topic left', () => {
        const popup = popupController()
        const c = controller({ popup })
        toggleSubTopicList(c, click(c))
        frame()
        c.topics = [MAIN]

        afterStripRender(c)

        expect(popup.close).toHaveBeenCalled()
        expect(popup.updateSubTopics).not.toHaveBeenCalled()
    })
})

describe('handleSubTopicListClose', () => {
    test('claims only the close of its own modal and unmarks the badges', () => {
        const popup = popupController()
        const c = controller({ popup })
        toggleSubTopicList(c, click(c))
        frame()

        expect(handleSubTopicListClose(c, { target: document.createElement('div') })).toBe(false)
        expect(handleSubTopicListClose(c, undefined)).toBe(false)
        expect(badge(c, 1).getAttribute('aria-expanded')).toBe('true')

        expect(handleSubTopicListClose(c, { target: modal(c) })).toBe(true)
        expect(badge(c, 1).getAttribute('aria-expanded')).toBe('false')
        expect(c._subTopicListParentId).toBeNull()
    })
})
