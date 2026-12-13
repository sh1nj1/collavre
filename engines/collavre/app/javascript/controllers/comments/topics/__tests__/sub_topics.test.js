/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const alertDialog = jest.fn()
const csrfFetch = jest.fn()
const renderMarkdownInContainer = jest.fn()
jest.unstable_mockModule('../../../../lib/utils/dialog', () => ({ alertDialog }))
jest.unstable_mockModule('../../../../lib/api/csrf_fetch', () => ({ default: csrfFetch }))
jest.unstable_mockModule('../../../../lib/utils/markdown', () => ({ renderMarkdownInContainer }))

const {
    groupSubTopics,
    familyRootId,
    applySubTopicVisibility,
    startSubTopic,
    startFromMessage,
    refreshAnchorPanel,
    openAnchorSource,
} = await import('../sub_topics')

const MAIN = { id: 1, name: 'Main' }
const SUB = { id: 5, name: 'Item two', parent_topic_id: 1, anchor_comment_id: 9 }

function controller(overrides = {}) {
    const listController = {
        clearSelection: jest.fn(),
        resetToLatest: jest.fn(),
        creativeId: '42',
    }
    const element = document.createElement('div')
    const anchorPanel = document.createElement('div')
    anchorPanel.hidden = true
    return {
        creativeId: '42',
        element,
        listTarget: document.createElement('div'),
        topics: [MAIN, SUB],
        archivedTopics: [],
        canManageTopics: true,
        canCreateTopic: true,
        canSetPrimaryAgent: true,
        hasAnchorPanelTarget: true,
        anchorPanelTarget: anchorPanel,
        renderTopics: jest.fn(),
        selectTopic: jest.fn(),
        application: { getControllerForElementAndIdentifier: jest.fn(() => listController) },
        listController,
        ...overrides,
    }
}

function response({ ok = true, status = 200, json = {}, text = '' } = {}) {
    return { ok, status, json: jest.fn().mockResolvedValue(json), text: jest.fn().mockResolvedValue(text) }
}

beforeEach(() => {
    jest.clearAllMocks()
    global.fetch = jest.fn()
    jest.spyOn(console, 'error').mockImplementation(() => {})
})

afterEach(() => {
    console.error.mockRestore()
})

describe('groupSubTopics', () => {
    test('folds sub-topics under a listed parent and keeps orphans at the top level', () => {
        const orphan = { id: 7, name: 'Orphan', parent_topic_id: 99 }
        const second = { id: 6, name: 'Item three', parent_topic_id: 1 }
        const { roots, children } = groupSubTopics([MAIN, SUB, orphan, second])

        expect(roots).toEqual([MAIN, orphan])
        expect(children.get('1')).toEqual([SUB, second])
        expect(children.has('99')).toBe(false)
    })
})

describe('familyRootId', () => {
    test('is the parent for a sub-topic, the topic itself otherwise, empty for All Messages', () => {
        const c = controller()
        expect(familyRootId(c, 5)).toBe('1')
        expect(familyRootId(c, 1)).toBe('1')
        expect(familyRootId(c, 123)).toBe('123')
        expect(familyRootId(c, '')).toBe('')
        expect(familyRootId({}, 3)).toBe('3')
    })

    test('finds archived sub-topics too', () => {
        const c = controller({ topics: [MAIN], archivedTopics: [SUB] })
        expect(familyRootId(c, 5)).toBe('1')
    })
})

describe('applySubTopicVisibility', () => {
    test('shows only the sub-topics of the open family', () => {
        const c = controller()
        c.listTarget.innerHTML = `
            <span class="topic-tag topic-sub topic-sub-collapsed" data-id="5" data-parent-topic-id="1"></span>
            <span class="topic-tag topic-sub" data-id="8" data-parent-topic-id="2"></span>
            <span class="topic-tag" data-id="1"></span>`
        const [mine, other] = c.listTarget.querySelectorAll('.topic-sub')

        applySubTopicVisibility(c, 5)
        expect(mine.classList.contains('topic-sub-collapsed')).toBe(false)
        expect(other.classList.contains('topic-sub-collapsed')).toBe(true)

        applySubTopicVisibility(c, '')
        expect(mine.classList.contains('topic-sub-collapsed')).toBe(true)
    })
})

describe('startSubTopic', () => {
    test('posts the message and selection, lists the new topic and opens it', async () => {
        const created = { id: 11, name: 'New', parent_topic_id: 1 }
        csrfFetch.mockResolvedValue(response({ status: 201, json: created }))
        const c = controller()

        await startSubTopic(c, '9', 'picked text')

        const [url, options] = csrfFetch.mock.calls[0]
        expect(url).toBe('/creatives/42/sub_topics')
        expect(options.method).toBe('POST')
        expect(JSON.parse(options.body)).toEqual({ comment_id: '9', quote: 'picked text' })
        expect(c.topics).toEqual([MAIN, SUB, created])
        expect(c.renderTopics).toHaveBeenCalledWith(c.topics, true, true, true)
        expect(c.listController.clearSelection).toHaveBeenCalled()
        expect(c.selectTopic).toHaveBeenCalledWith('11', { userInitiated: true })
        expect(c._startingSubTopic).toBe(false)
    })

    test('reopening a listed sub-topic does not list it twice, and no selection sends a null quote', async () => {
        csrfFetch.mockResolvedValue(response({ json: SUB }))
        const c = controller({ topics: undefined, archivedTopics: [SUB] })

        await startSubTopic(c, '9')

        expect(JSON.parse(csrfFetch.mock.calls[0][1].body).quote).toBeNull()
        expect(c.renderTopics).not.toHaveBeenCalled()
        expect(c.selectTopic).toHaveBeenCalledWith('5', { userInitiated: true })
    })

    test('lists the topic even when no topic list has loaded yet', async () => {
        csrfFetch.mockResolvedValue(response({ json: SUB }))
        const c = controller({ topics: undefined, archivedTopics: undefined })
        c.application.getControllerForElementAndIdentifier.mockReturnValue(null)

        await startSubTopic(c, '9')

        expect(c.topics).toEqual([SUB])
        expect(c.selectTopic).toHaveBeenCalled()
    })

    test('shows the server error, or the fallback when the body is not JSON', async () => {
        const c = controller()
        csrfFetch.mockResolvedValue(response({ ok: false, status: 422, json: { error: 'Nope' } }))
        await startSubTopic(c, '9')
        expect(alertDialog).toHaveBeenLastCalledWith('Nope')

        csrfFetch.mockResolvedValue(response({ ok: false, status: 422, json: {} }))
        await startSubTopic(c, '9')
        expect(alertDialog).toHaveBeenLastCalledWith('Unable to start the sub-topic.')

        c.element.dataset.subTopicStartError = 'Localized failure'
        const broken = response({ ok: false, status: 500 })
        broken.json.mockRejectedValue(new Error('not json'))
        csrfFetch.mockResolvedValue(broken)
        await startSubTopic(c, '9')
        expect(alertDialog).toHaveBeenLastCalledWith('Localized failure')
        expect(c.selectTopic).not.toHaveBeenCalled()
    })

    test('ignores calls without a creative or message, while one is in flight, and survives a network error', async () => {
        await startSubTopic(controller({ creativeId: null }), '9')
        await startSubTopic(controller(), '')
        await startSubTopic(controller({ _startingSubTopic: true }), '9')
        expect(csrfFetch).not.toHaveBeenCalled()

        csrfFetch.mockRejectedValue(new Error('offline'))
        const c = controller()
        await startSubTopic(c, '9')
        expect(console.error).toHaveBeenCalled()
        expect(c._startingSubTopic).toBe(false)
    })
})

describe('refreshAnchorPanel', () => {
    test('loads and renders the pinned original for a sub-topic, once', async () => {
        global.fetch.mockResolvedValue(response({ text: '<div class="sub-topic-anchor">Original</div>' }))
        const c = controller()

        await refreshAnchorPanel(c, 5)

        expect(global.fetch.mock.calls[0][0]).toBe('/creatives/42/sub_topics/5')
        expect(c.anchorPanelTarget.hidden).toBe(false)
        expect(c.anchorPanelTarget.textContent).toBe('Original')
        expect(c.anchorPanelTarget.dataset.topicId).toBe('5')
        expect(renderMarkdownInContainer).toHaveBeenCalledWith(c.anchorPanelTarget)

        await refreshAnchorPanel(c, 5)
        expect(global.fetch).toHaveBeenCalledTimes(1)
    })

    test('hides the panel for an ordinary topic and for All Messages', async () => {
        global.fetch.mockResolvedValue(response({ text: '<div>Original</div>' }))
        const c = controller()
        await refreshAnchorPanel(c, 5)

        await refreshAnchorPanel(c, 1)

        expect(c.anchorPanelTarget.hidden).toBe(true)
        expect(c.anchorPanelTarget.children.length).toBe(0)
        expect(c.anchorPanelTarget.dataset.topicId).toBeUndefined()
        await refreshAnchorPanel(c, '')
        expect(c.anchorPanelTarget.hidden).toBe(true)
    })

    test('hides the panel when the server has nothing to pin or fails', async () => {
        const c = controller()
        global.fetch.mockResolvedValue(response({ status: 204 }))
        await refreshAnchorPanel(c, 5)
        expect(c.anchorPanelTarget.hidden).toBe(true)

        global.fetch.mockResolvedValue(response({ ok: false, status: 403 }))
        await refreshAnchorPanel(c, 5)
        expect(c.anchorPanelTarget.hidden).toBe(true)

        global.fetch.mockRejectedValue(new Error('offline'))
        await refreshAnchorPanel(c, 5)
        expect(c.anchorPanelTarget.hidden).toBe(true)
        expect(console.error).toHaveBeenCalled()
    })

    test('a response that arrives after the selection moved on is dropped', async () => {
        let resolveText
        const slow = response()
        slow.text.mockReturnValue(new Promise(resolve => { resolveText = resolve }))
        global.fetch.mockResolvedValue(slow)
        const c = controller()

        const pending = refreshAnchorPanel(c, 5)
        await refreshAnchorPanel(c, 1)
        resolveText('<div>Stale</div>')
        await pending

        expect(c.anchorPanelTarget.hidden).toBe(true)
        expect(c.anchorPanelTarget.textContent).toBe('')
    })

    test('a failure that arrives after the selection moved on leaves the newer panel alone', async () => {
        let rejectFetch
        global.fetch.mockReturnValueOnce(new Promise((_, reject) => { rejectFetch = reject }))
        const other = { id: 6, name: 'Other', parent_topic_id: 1 }
        const c = controller({ topics: [MAIN, SUB, other] })

        const pending = refreshAnchorPanel(c, 5)
        global.fetch.mockResolvedValue(response({ text: '<div>Newer</div>' }))
        await refreshAnchorPanel(c, 6)
        rejectFetch(new Error('offline'))
        await pending

        expect(c.anchorPanelTarget.hidden).toBe(false)
        expect(c.anchorPanelTarget.textContent).toBe('Newer')
    })

    test('does nothing without a panel', async () => {
        await refreshAnchorPanel(controller({ hasAnchorPanelTarget: false }), 5)
        expect(global.fetch).not.toHaveBeenCalled()
    })
})

describe('openAnchorSource', () => {
    function click(dataset) {
        return { currentTarget: { dataset } }
    }

    test('goes back to the parent topic scrolled to the original message', () => {
        const c = controller()

        openAnchorSource(c, click({ topicId: '1', commentId: '9' }))

        expect(c.selectTopic).toHaveBeenCalledWith('1', { userInitiated: true })
        expect(c.listController.highlightAfterLoad).toBe('9')
        expect(c.listController.highlightCreativeId).toBe('42')
        expect(c.listController.resetToLatest).toHaveBeenCalled()
    })

    test('only switches topic when the original message is gone or there is no list', () => {
        const c = controller()
        openAnchorSource(c, click({ topicId: '1', commentId: '' }))
        expect(c.selectTopic).toHaveBeenCalled()
        expect(c.listController.resetToLatest).not.toHaveBeenCalled()

        const noList = controller()
        noList.application.getControllerForElementAndIdentifier.mockReturnValue(null)
        openAnchorSource(noList, click({ topicId: '1', commentId: '9' }))
        expect(noList.selectTopic).toHaveBeenCalled()
    })

    test('a list without a creative still highlights, and no parent means no navigation', () => {
        const c = controller()
        c.listController.creativeId = null
        openAnchorSource(c, click({ topicId: '1', commentId: '9' }))
        expect(c.listController.highlightCreativeId).toBe('')

        const detached = controller()
        openAnchorSource(detached, click({ topicId: '', commentId: '9' }))
        expect(detached.selectTopic).not.toHaveBeenCalled()
    })
})

describe('startFromMessage', () => {
    function build({ inMessage = true } = {}) {
        document.body.innerHTML = inMessage
            ? `<div class="comment-item" data-comment-id="9">
                 <div class="comment-content"><p>First item</p><p id="second">Second item</p></div>
                 <p id="outside">Author</p>
                 <button id="start"></button>
               </div>`
            : '<button id="start"></button>'
        csrfFetch.mockResolvedValue(response({ json: SUB }))
        return { currentTarget: document.getElementById('start'), preventDefault: jest.fn() }
    }

    function select(id) {
        const range = document.createRange()
        range.selectNodeContents(document.getElementById(id))
        window.getSelection().removeAllRanges()
        window.getSelection().addRange(range)
    }

    afterEach(() => {
        window.getSelection().removeAllRanges()
        document.body.innerHTML = ''
    })

    test('starts a sub-topic for the whole message when nothing is selected', async () => {
        const event = build()

        await startFromMessage(controller(), event)

        expect(event.preventDefault).toHaveBeenCalled()
        expect(JSON.parse(csrfFetch.mock.calls[0][1].body)).toEqual({ comment_id: '9', quote: null })
    })

    test('narrows the sub-topic to the passage selected in the message body and clears the selection', async () => {
        const event = build()
        select('second')

        await startFromMessage(controller(), event)

        expect(JSON.parse(csrfFetch.mock.calls[0][1].body).quote).toBe('Second item')
        expect(window.getSelection().rangeCount).toBe(0)
    })

    test('from the pinned original, starts another sub-topic of the same message', async () => {
        document.body.innerHTML = `<div class="sub-topic-anchor" data-anchor-comment-id="9">
            <button id="start"></button>
            <div class="comment-content"><p id="second">Second item</p></div>
          </div>`
        csrfFetch.mockResolvedValue(response({ json: SUB }))
        select('second')

        await startFromMessage(controller(), { currentTarget: document.getElementById('start'), preventDefault: jest.fn() })

        expect(JSON.parse(csrfFetch.mock.calls[0][1].body)).toEqual({ comment_id: '9', quote: 'Second item' })
    })

    test('does nothing when the original of the pinned panel is gone', async () => {
        document.body.innerHTML = '<div class="sub-topic-anchor" data-anchor-comment-id=""><button id="start"></button></div>'

        await startFromMessage(controller(), { currentTarget: document.getElementById('start'), preventDefault: jest.fn() })

        expect(csrfFetch).not.toHaveBeenCalled()
    })

    test('a selection outside the message body is not a passage', async () => {
        const event = build()
        select('outside')

        await startFromMessage(controller(), event)

        expect(JSON.parse(csrfFetch.mock.calls[0][1].body).quote).toBeNull()
    })

    test('a message without a body, or a missing selection API, means the whole message', async () => {
        const event = build()
        document.querySelector('.comment-content').remove()
        select('outside')
        await startFromMessage(controller(), event)
        expect(JSON.parse(csrfFetch.mock.calls[0][1].body).quote).toBeNull()

        const getSelection = jest.spyOn(window, 'getSelection').mockReturnValue(null)
        await startFromMessage(controller(), build())
        expect(JSON.parse(csrfFetch.mock.calls[1][1].body).quote).toBeNull()
        getSelection.mockRestore()
    })

    test('does nothing outside a message', () => {
        expect(startFromMessage(controller(), build({ inMessage: false }))).toBeUndefined()
        expect(csrfFetch).not.toHaveBeenCalled()
    })
})
