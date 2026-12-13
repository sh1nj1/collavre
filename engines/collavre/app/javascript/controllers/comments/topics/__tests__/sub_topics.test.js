/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const alertDialog = jest.fn()
const csrfFetch = jest.fn()
const fetchNextTopicName = jest.fn()
jest.unstable_mockModule('../../../../lib/utils/dialog', () => ({ alertDialog }))
jest.unstable_mockModule('../../../../lib/api/csrf_fetch', () => ({ default: csrfFetch }))
jest.unstable_mockModule('../../../../lib/api/topics', () => ({ fetchNextTopicName }))

const {
    groupSubTopics,
    familyRootId,
    applySubTopicVisibility,
    startSubTopic,
    startFromMessage,
    startTopicFromQuote,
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
    const formController = { appendReviewQuote: jest.fn() }
    return {
        creativeId: '42',
        element,
        listTarget: document.createElement('div'),
        topics: [MAIN, SUB],
        archivedTopics: [],
        canManageTopics: true,
        canCreateTopic: true,
        canSetPrimaryAgent: true,
        renderTopics: jest.fn(),
        selectTopic: jest.fn(),
        application: {
            getControllerForElementAndIdentifier: jest.fn((_el, name) => (name === 'comments--form' ? formController : listController)),
        },
        listController,
        formController,
        createTopic: jest.fn(),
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

describe('the selected passage', () => {
    test('becomes a question quote of the original message in the composer', async () => {
        csrfFetch.mockResolvedValue(response({ json: SUB }))
        const c = controller()
        const ranges = [{ id: 9, start: 0, end: 4 }]

        await startSubTopic(c, '9', 'picked text', { ranges })

        expect(c.formController.appendReviewQuote).toHaveBeenCalledWith('9', 'picked text', { type: 'question', ranges })
        expect(c.selectTopic.mock.invocationCallOrder[0])
            .toBeLessThan(c.formController.appendReviewQuote.mock.invocationCallOrder[0])
    })

    test('is not quoted without a selection or without a composer', async () => {
        csrfFetch.mockResolvedValue(response({ json: SUB }))
        const c = controller()
        await startSubTopic(c, '9')
        expect(c.formController.appendReviewQuote).not.toHaveBeenCalled()

        const bare = controller()
        bare.application.getControllerForElementAndIdentifier.mockReturnValue(null)
        await startSubTopic(bare, '9', 'picked text')
        expect(bare.selectTopic).toHaveBeenCalled()
    })
})

describe('startTopicFromQuote', () => {
    test('names the topic after the passage, without markdown noise and cut to length', async () => {
        const c = controller()
        c.createTopic.mockResolvedValue(true)

        expect(await startTopicFromQuote(c, '## **Plan**   item\n`one`')).toBe(true)
        expect(c.createTopic).toHaveBeenCalledWith('Plan item one', { quiet: true })

        await startTopicFromQuote(c, 'x'.repeat(40))
        expect(c.createTopic).toHaveBeenLastCalledWith(`${'x'.repeat(31)}…`, { quiet: true })
        expect(fetchNextTopicName).not.toHaveBeenCalled()
    })

    test('falls back to the next default name when the preferred one is refused or empty', async () => {
        const c = controller()
        c.createTopic.mockResolvedValueOnce(false).mockResolvedValueOnce(true)
        fetchNextTopicName.mockResolvedValue('Topic 3')

        expect(await startTopicFromQuote(c, 'Taken')).toBe(true)
        expect(c.createTopic).toHaveBeenLastCalledWith('Topic 3')

        c.createTopic.mockClear()
        c.createTopic.mockResolvedValue(false)
        expect(await startTopicFromQuote(c, '***')).toBe(false)
        expect(c.createTopic).toHaveBeenCalledTimes(1)
        expect(await startTopicFromQuote(c, undefined)).toBe(false)
    })

    test('gives up without a creative or without a fallback name', async () => {
        expect(await startTopicFromQuote(controller({ creativeId: null }), 'Text')).toBe(false)

        const c = controller()
        c.createTopic.mockResolvedValue(false)
        fetchNextTopicName.mockResolvedValue(null)
        expect(await startTopicFromQuote(c, 'Text')).toBe(false)
        expect(c.createTopic).toHaveBeenCalledTimes(1)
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

    test('a blank selection means the whole message, also before archived topics have loaded', async () => {
        const event = build()
        document.getElementById('second').textContent = '   '
        select('second')
        const c = controller({ archivedTopics: undefined })

        await startFromMessage(c, event)

        expect(JSON.parse(csrfFetch.mock.calls[0][1].body).quote).toBeNull()
        expect(c.formController.appendReviewQuote).not.toHaveBeenCalled()
    })

    test('the selected passage is quoted with its place in the message', async () => {
        const event = build()
        select('second')
        const c = controller()

        await startFromMessage(c, event)

        const [commentId, text, options] = c.formController.appendReviewQuote.mock.calls[0]
        expect([commentId, text, options.type]).toEqual(['9', 'Second item', 'question'])
        expect(options.ranges[0]).toMatchObject({ id: 9 })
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
