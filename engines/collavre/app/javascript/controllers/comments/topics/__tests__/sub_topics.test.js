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
    openSubTopic,
    subTopicsOf,
    subTopicCountHtml,
    subTopicCrumbHtml,
    renderSubTopicCrumb,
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
    test('is the parent chip for a sub-topic, the topic itself otherwise, empty for All Messages', () => {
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

    test('a sub-topic whose parent has no chip stands for itself', () => {
        const c = controller({ topics: [SUB], archivedTopics: [MAIN] })
        expect(familyRootId(c, 5)).toBe('5')
        expect(openSubTopic(c, 5)).toBeNull()
        expect(openSubTopic({ archivedTopics: [SUB] }, 5)).toBeNull()
    })
})

describe('openSubTopic', () => {
    test('pairs a sub-topic with its listed parent and ignores every other selection', () => {
        const c = controller()
        expect(openSubTopic(c, '5')).toEqual({ topic: SUB, parent: MAIN })
        expect(openSubTopic(c, 1)).toBeNull()
        expect(openSubTopic(c, '')).toBeNull()
        expect(openSubTopic(c, 404)).toBeNull()
        expect(openSubTopic({}, 5)).toBeNull()
    })
})

describe('subTopicsOf', () => {
    test('lists a topic\'s sub-topics, unread first and then the most recent', () => {
        const older = { id: 6, name: 'Older unread', parent_topic_id: 1, unread_count: 3 }
        const newest = { id: 9, name: 'Newest', parent_topic_id: 1, unread_count: 0 }
        const elsewhere = { id: 8, name: 'Elsewhere', parent_topic_id: 2 }
        const c = controller({ topics: [MAIN, SUB, older, newest, elsewhere] })

        expect(subTopicsOf(c, '1').map(topic => topic.id)).toEqual([6, 9, 5])
        expect(subTopicsOf(c, 3)).toEqual([])
        expect(subTopicsOf({}, 1)).toEqual([])
    })
})

describe('subTopicCountHtml', () => {
    const badge = html => {
        const holder = document.createElement('div')
        holder.innerHTML = html
        return holder.firstElementChild
    }

    test('is a button that opens the list of the parent\'s sub-topics', () => {
        const c = controller()
        c.element.dataset.subTopicCountTitle = 'Sub %{count}'
        const el = badge(subTopicCountHtml(c, 1, [SUB, { ...SUB, id: 6, unread_count: 2 }]))

        expect(el.tagName).toBe('BUTTON')
        expect(el.textContent).toBe('↳ 2')
        expect(el.dataset.parentTopicId).toBe('1')
        expect(el.title).toBe('Sub 2')
        expect(el.getAttribute('aria-label')).toBe('Sub 2')
        expect(el.getAttribute('aria-expanded')).toBe('false')
        expect(el.classList.contains('topic-sub-count--unread')).toBe(true)
        for (const type of ['pointerdown', 'pointerup', 'pointercancel', 'click']) {
            expect(el.dataset.action).toContain(`${type}->comments--topics#subTopicListBadge`)
        }
    })

    test('is quiet without unread messages and absent without sub-topics', () => {
        const c = controller()
        const el = badge(subTopicCountHtml(c, 1, [SUB]))
        expect(el.classList.contains('topic-sub-count--unread')).toBe(false)
        expect(el.title).toBe('1 sub-topics')
        expect(subTopicCountHtml(c, 1, [])).toBe('')
    })
})

describe('sub-topic breadcrumb', () => {
    function crumbController(overrides = {}) {
        const c = controller(overrides)
        c.subTopicCrumbTarget = document.createElement('div')
        c.hasSubTopicCrumbTarget = true
        return c
    }

    test('names the parent as the way back and the open sub-topic', () => {
        const c = controller()
        c.element.dataset.subTopicBackText = 'Go to #%{topic}'
        const holder = document.createElement('div')
        holder.innerHTML = subTopicCrumbHtml(c, { topic: { ...SUB, anchor_quote: 'The <b>passage</b>' }, parent: MAIN })

        const back = holder.querySelector('.sub-topic-crumb-back')
        expect(back.dataset.id).toBe('1')
        expect(back.dataset.action).toBe('click->comments--topics#select')
        expect(back.title).toBe('Go to #Main')
        expect(back.textContent).toContain('#Main')
        const name = holder.querySelector('.sub-topic-crumb-name')
        expect(name.textContent).toBe('↳ Item two')
        expect(name.title).toBe('The <b>passage</b>')
    })

    test('escapes names and falls back to the default label and the display name', () => {
        const parent = { id: 1, name: 'history', display_name: '<i>History</i>' }
        const holder = document.createElement('div')
        holder.innerHTML = subTopicCrumbHtml(controller(), { topic: { id: 5, name: '<script>x</script>' }, parent })

        expect(holder.querySelector('script')).toBeNull()
        expect(holder.querySelector('i')).toBeNull()
        expect(holder.querySelector('.sub-topic-crumb-back').title).toBe('Back to #history')
        expect(holder.querySelector('.sub-topic-crumb-back').textContent).toContain('<i>History</i>')
        expect(holder.querySelector('.sub-topic-crumb-name').title).toBe('<script>x</script>')
    })

    test('tolerates topics without names', () => {
        const holder = document.createElement('div')
        holder.innerHTML = subTopicCrumbHtml(controller(), { topic: { id: 5 }, parent: { id: 1 } })
        expect(holder.querySelector('.sub-topic-crumb-name').textContent).toBe('↳ ')
        expect(holder.querySelector('.sub-topic-crumb-name').title).toBe('')
    })

    test('is shown only while a sub-topic is open', () => {
        const c = crumbController({ currentTopicId: '5' })
        renderSubTopicCrumb(c)
        expect(c.subTopicCrumbTarget.hidden).toBe(false)
        expect(c.subTopicCrumbTarget.querySelector('.sub-topic-crumb-name').textContent).toBe('↳ Item two')

        c.currentTopicId = '1'
        renderSubTopicCrumb(c)
        expect(c.subTopicCrumbTarget.hidden).toBe(true)
        expect(c.subTopicCrumbTarget.innerHTML).toBe('')
    })

    test('does nothing in a chat without the breadcrumb', () => {
        expect(() => renderSubTopicCrumb(controller({ currentTopicId: '5' }))).not.toThrow()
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

    test('opens a whole-message sub-topic without adding an empty quote', async () => {
        csrfFetch.mockResolvedValue(response({ json: SUB }))
        const c = controller()
        await startSubTopic(c, '9')
        expect(JSON.parse(csrfFetch.mock.calls[0][1].body)).toStrictEqual({ comment_id: '9' })
        expect(selectCreatedTopic).toHaveBeenCalledWith(c, String(SUB.id))
        expect(c.formController.appendReviewQuote).not.toHaveBeenCalled()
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
