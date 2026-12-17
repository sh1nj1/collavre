/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import {
    topicListData,
    topicListPopupFor,
    setTopicListButtonExpanded,
    openTopicListPopup,
    refreshOpenTopicListPopup,
    prepareTopicListToggle,
} from '../topic_list_popup'

function popupController(isOpen) {
    return {
        popup: { isOpen: () => isOpen },
        openForTopics: jest.fn(),
        close: jest.fn(),
        updateTopics: jest.fn(),
    }
}

function controller({ popup = null, overrides = {} } = {}) {
    const element = document.createElement('div')
    document.body.appendChild(element)
    const button = document.createElement('button')
    return {
        element,
        topics: [{ id: 1 }],
        archivedTopics: [{ id: 2 }],
        mainTopicId: '1',
        hasTopicListButtonTarget: true,
        topicListButtonTarget: button,
        topicListToggleGuard: { consume: jest.fn(() => false), prepare: jest.fn() },
        selectTopic: jest.fn(),
        application: { getControllerForElementAndIdentifier: jest.fn(() => popup) },
        ...overrides,
    }
}

function clickEvent() {
    return { currentTarget: { getBoundingClientRect: () => ({ left: 1, top: 2 }) } }
}

afterEach(() => {
    document.body.innerHTML = ''
})

const DEFAULT_LABELS = { archive: 'Archive', unarchive: 'Restore', remove: 'Delete' }

test('topicListData snapshots the caches with defaults', () => {
    const c = controller()
    c.element.dataset.topicMainText = 'Everything'
    expect(topicListData(c)).toEqual({
        topics: [{ id: 1 }], archivedTopics: [{ id: 2 }], mainTopicId: '1', allMessagesLabel: 'Everything',
        canManage: false, reservedTopicIds: ['1'], labels: DEFAULT_LABELS,
    })
    expect(topicListData(controller({ overrides: { topics: null, archivedTopics: undefined, mainTopicId: null } })))
        .toEqual({
            topics: [], archivedTopics: [], mainTopicId: null, allMessagesLabel: 'All Messages',
            canManage: false, reservedTopicIds: [], labels: DEFAULT_LABELS,
        })
})

test('topicListData hands a manager the row controls: reserved topics and localized labels', () => {
    const c = controller({ overrides: { canManageTopics: true, systemTopicId: '9' } })
    Object.assign(c.element.dataset, { topicArchiveText: '아카이브', topicUnarchiveText: '복원', topicDeleteText: '삭제' })

    expect(topicListData(c)).toMatchObject({
        canManage: true,
        reservedTopicIds: ['1', '9'],
        labels: { archive: '아카이브', unarchive: '복원', remove: '삭제' },
    })
})

test('topicListData leaves sub-topics to the list behind their topic\'s badge', () => {
    const topics = [{ id: 1 }, { id: 5, parent_topic_id: 1 }, { id: 7, parent_topic_id: 99 }]
    expect(topicListData(controller({ overrides: { topics } })).topics).toEqual([{ id: 1 }, { id: 7, parent_topic_id: 99 }])
})

test('topicListPopupFor tolerates a missing modal', () => {
    const c = controller()
    expect(topicListPopupFor(c, null)).toBeNull()
    expect(c.application.getControllerForElementAndIdentifier).not.toHaveBeenCalled()
})

test('setTopicListButtonExpanded updates aria-expanded only when the button exists', () => {
    const c = controller()
    setTopicListButtonExpanded(c, true)
    expect(c.topicListButtonTarget.getAttribute('aria-expanded')).toBe('true')
    const without = controller({ overrides: { hasTopicListButtonTarget: false } })
    setTopicListButtonExpanded(without, true)
    expect(without.topicListButtonTarget.hasAttribute('aria-expanded')).toBe(false)
})

describe('openTopicListPopup', () => {
    test('does nothing when the toggle guard consumes the click', () => {
        const c = controller()
        c.topicListToggleGuard.consume.mockReturnValue(true)
        openTopicListPopup(c, clickEvent())
        expect(document.getElementById('topic-list-modal')).toBeNull()
    })

    test('creates the modal on first use and opens it on the next frame', () => {
        const popup = popupController(false)
        const c = controller({ popup })
        c.element.dataset.topicSearchPlaceholderText = 'Find…'
        let frame
        global.requestAnimationFrame = fn => { frame = fn; return 1 }
        openTopicListPopup(c, clickEvent())

        const modal = c.element.querySelector('#topic-list-modal')
        expect(modal.dataset.controller).toBe('topic-list')
        expect(modal.style.display).toBe('none')
        expect(modal.querySelector('input').placeholder).toBe('Find…')

        frame()
        expect(popup.openForTopics).toHaveBeenCalledWith(topicListData(c), { left: 1, top: 2 }, expect.any(Function), c.element)
        expect(c.topicListButtonTarget.getAttribute('aria-expanded')).toBe('true')
        popup.openForTopics.mock.calls[0][2]({ id: 5 })
        expect(c.selectTopic).toHaveBeenCalledWith(5, { userInitiated: true })
    })

    test('logs when the popup controller never connects', () => {
        const error = jest.spyOn(console, 'error').mockImplementation(() => {})
        const c = controller({ popup: null })
        global.requestAnimationFrame = fn => { fn(); return 1 }
        openTopicListPopup(c, clickEvent())
        expect(c.element.querySelector('input').placeholder).toBe('Search topics...')
        expect(error).toHaveBeenCalledWith('topic-list controller not found after creation')
        error.mockRestore()
    })

    test('reopens an existing closed popup and closes an open one', () => {
        const closed = popupController(false)
        const c = controller({ popup: closed })
        const modal = document.createElement('div')
        modal.id = 'topic-list-modal'
        c.element.appendChild(modal)

        openTopicListPopup(c, clickEvent())
        expect(closed.openForTopics).toHaveBeenCalled()

        const open = popupController(true)
        c.application.getControllerForElementAndIdentifier.mockReturnValue(open)
        openTopicListPopup(c, clickEvent())
        expect(open.close).toHaveBeenCalled()
        expect(c.topicListButtonTarget.getAttribute('aria-expanded')).toBe('false')

        c.application.getControllerForElementAndIdentifier.mockReturnValue(null)
        openTopicListPopup(c, clickEvent())
        expect(c.element.querySelectorAll('#topic-list-modal').length).toBe(1)
    })
})

describe('refreshOpenTopicListPopup', () => {
    test('pushes fresh data only into an open popup', () => {
        const open = popupController(true)
        const c = controller({ popup: open })
        refreshOpenTopicListPopup(c)
        expect(open.updateTopics).not.toHaveBeenCalled()

        const modal = document.createElement('div')
        modal.id = 'topic-list-modal'
        c.element.appendChild(modal)
        refreshOpenTopicListPopup(c)
        expect(open.updateTopics).toHaveBeenCalledWith(topicListData(c))

        const closed = popupController(false)
        c.application.getControllerForElementAndIdentifier.mockReturnValue(closed)
        refreshOpenTopicListPopup(c)
        expect(closed.updateTopics).not.toHaveBeenCalled()
    })
})

describe('prepareTopicListToggle', () => {
    test('tells the guard whether the popup was open at pointerdown', () => {
        const c = controller({ popup: popupController(true) })
        const event = {}
        prepareTopicListToggle(c, event)
        expect(c.topicListToggleGuard.prepare).toHaveBeenLastCalledWith(event, false)

        const modal = document.createElement('div')
        modal.id = 'topic-list-modal'
        c.element.appendChild(modal)
        prepareTopicListToggle(c, event)
        expect(c.topicListToggleGuard.prepare).toHaveBeenLastCalledWith(event, true)
    })
})

test('search opens with active topics and updates when archived names arrive', async () => {
    const previous = global.fetch
    const popup = popupController(false)
    const c = controller({ popup, overrides: {
        creativeId: '42', archiveDeferred: true, _loadTopicsVersion: 1,
        pruneArchivedBadges: jest.fn(), refreshOpenTopicListPopup: () => refreshOpenTopicListPopup(c),
    } })
    const modal = document.createElement('div')
    modal.id = 'topic-list-modal'
    c.element.appendChild(modal)
    const archived = [{ id: 2, name: 'Past' }]
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: async () => ({ archived_topics: archived }) })
    try {
        openTopicListPopup(c, clickEvent())
        expect(popup.openForTopics.mock.calls[0][0].archivedTopics).toEqual([])
        popup.popup.isOpen = () => true
        await c.archiveRequest.promise
        expect(popup.updateTopics).toHaveBeenCalledWith(expect.objectContaining({ archivedTopics: archived }))
    } finally { global.fetch = previous }
})
