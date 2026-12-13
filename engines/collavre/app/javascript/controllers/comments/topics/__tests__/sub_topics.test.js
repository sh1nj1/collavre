/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const alertDialog = jest.fn()
const csrfFetch = jest.fn()
const selectCreatedTopic = jest.fn()
jest.unstable_mockModule('../../../../lib/utils/dialog', () => ({ alertDialog }))
jest.unstable_mockModule('../../../../lib/api/csrf_fetch', () => ({ default: csrfFetch }))
jest.unstable_mockModule('../topic_creation_actions', () => ({ selectCreatedTopic }))

const {
    groupSubTopics,
    familyRootId,
    applySubTopicVisibility,
    startSubTopic,
} = await import('../sub_topics')

const MAIN = { id: 1, name: 'Main' }
const SUB = { id: 5, name: 'Item two', parent_topic_id: 1 }

function controller(overrides = {}) {
    const element = document.createElement('div')
    const formController = { appendReviewQuote: jest.fn() }
    return {
        creativeId: '42',
        element,
        listTarget: document.createElement('div'),
        topics: [MAIN, SUB],
        archivedTopics: [],
        dispatch: jest.fn(),
        changeDetail: jest.fn(topicId => ({ topicId, mainTopicId: '1' })),
        application: { getControllerForElementAndIdentifier: jest.fn(() => formController) },
        formController,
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
    test('posts the message and passage, then opens the topic the way a created topic is opened', async () => {
        csrfFetch.mockResolvedValue(response({ status: 201, json: { id: 11, name: 'New', parent_topic_id: 1 } }))
        const c = controller()

        await startSubTopic(c, '9', 'picked text')

        const [url, options] = csrfFetch.mock.calls[0]
        expect(url).toBe('/creatives/42/sub_topics')
        expect(options.method).toBe('POST')
        expect(JSON.parse(options.body)).toEqual({ comment_id: '9', quote: 'picked text' })
        expect(selectCreatedTopic).toHaveBeenCalledWith(c, '11')
        expect(c.dispatch).toHaveBeenCalledWith('change', { detail: { topicId: '11', mainTopicId: '1' } })
        expect(c._startingSubTopic).toBe(false)
    })

    test('quotes the passage in the composer once the sub-topic is open', async () => {
        csrfFetch.mockResolvedValue(response({ json: SUB }))
        const c = controller()
        const ranges = [{ id: 9, start: 0, end: 4 }]

        await startSubTopic(c, '9', 'picked text', { ranges })

        expect(c.formController.appendReviewQuote).toHaveBeenCalledWith('9', 'picked text', { type: 'question', ranges })
        expect(c.dispatch.mock.invocationCallOrder[0])
            .toBeLessThan(c.formController.appendReviewQuote.mock.invocationCallOrder[0])
    })

    test('opens the sub-topic even without a composer', async () => {
        csrfFetch.mockResolvedValue(response({ json: SUB }))
        const c = controller()
        c.application.getControllerForElementAndIdentifier.mockReturnValue(null)

        await startSubTopic(c, '9', 'picked text')

        expect(selectCreatedTopic).toHaveBeenCalledWith(c, '5')
    })

    test('shows the server error, or the fallback when the body is not JSON', async () => {
        const c = controller()
        csrfFetch.mockResolvedValue(response({ ok: false, status: 422, json: { error: 'Nope' } }))
        await startSubTopic(c, '9', 'picked')
        expect(alertDialog).toHaveBeenLastCalledWith('Nope')

        csrfFetch.mockResolvedValue(response({ ok: false, status: 422, json: {} }))
        await startSubTopic(c, '9', 'picked')
        expect(alertDialog).toHaveBeenLastCalledWith('Unable to start the sub-topic.')

        c.element.dataset.subTopicStartError = 'Localized failure'
        const broken = response({ ok: false, status: 500 })
        broken.json.mockRejectedValue(new Error('not json'))
        csrfFetch.mockResolvedValue(broken)
        await startSubTopic(c, '9', 'picked')
        expect(alertDialog).toHaveBeenLastCalledWith('Localized failure')
        expect(selectCreatedTopic).not.toHaveBeenCalled()
        expect(c.formController.appendReviewQuote).not.toHaveBeenCalled()
    })

    test('ignores calls without a creative or message, while one is in flight, and survives a network error', async () => {
        await startSubTopic(controller({ creativeId: null }), '9', 'picked')
        await startSubTopic(controller(), '', 'picked')
        await startSubTopic(controller({ _startingSubTopic: true }), '9', 'picked')
        expect(csrfFetch).not.toHaveBeenCalled()

        csrfFetch.mockRejectedValue(new Error('offline'))
        const c = controller()
        await startSubTopic(c, '9', 'picked')
        expect(console.error).toHaveBeenCalled()
        expect(c._startingSubTopic).toBe(false)
    })
})
