/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { followBroadcastTopic, applyLastTopicPreference, handleLastTopicChanged } from '../last_topic_broadcast'
import SelfEchoClaims from '../self_echo_claims'
import { isLastTopicSaveFromThisTab } from '../self_echo_ordering'
import { LAST_TOPIC_SAVE_WINDOW_NAME_PREFIX } from '../save_order_state'
import { fakeTopics, claim } from './topics_fixture'

function setup(overrides) {
    const topics = fakeTopics(overrides)
    const claims = new SelfEchoClaims(topics)
    topics.isRetiredSelfEcho = clientId => claims.isRetired(clientId)
    topics.consumeSelfEcho = (clientId, revision) => claims.consume(clientId, revision)
    topics.isLastTopicSaveFromThisTab = isLastTopicSaveFromThisTab
    return topics
}

afterEach(() => { window.name = '' })

test('followBroadcastTopic shows the broadcast topic without writing it back', () => {
    const topics = setup({ _pendingPick: { creativeId: '42', topicId: '3' } })

    followBroadcastTopic(topics, '5')

    expect(topics.reloadTopicSelection.clear).toHaveBeenCalledWith('42')
    expect(topics.cancelPendingSaveLastTopic).toHaveBeenCalled()
    expect(topics._pendingPick).toBeNull()
    expect(topics.selectTopic).toHaveBeenLastCalledWith('5', { pick: false, persist: false })
})

describe('applyLastTopicPreference', () => {
    test('follows a changed preference', () => {
        const topics = setup()
        applyLastTopicPreference(topics, { newTopicId: '5', allMessages: false })
        expect(topics.lastKnownRemoteTopicIdFor('42')).toBe('5')
        expect(topics.serverLastTopicId).toBe('5')
        expect(topics.selectTopic).toHaveBeenCalledWith('5', { pick: false, persist: false })
    })

    test('follows a switch to All Messages even when the id is unchanged', () => {
        const topics = setup()
        applyLastTopicPreference(topics, { newTopicId: '', allMessages: true })
        expect(topics._explicitAllMessagesSelection).toBe(true)
        expect(topics.selectTopic).toHaveBeenCalledWith('', { pick: false, persist: false })
    })

    test('does nothing more when the preference is unchanged', () => {
        const topics = setup({ serverLastTopicId: '5' })
        applyLastTopicPreference(topics, { newTopicId: '5', allMessages: false })
        expect(topics.selectTopic).not.toHaveBeenCalled()
    })

    test('records but does not follow under a deep link, and cancels its queued save', () => {
        const topics = setup({ hasDeepLinkSelection: true })
        applyLastTopicPreference(topics, { newTopicId: '5', allMessages: false })
        expect(topics.cancelPendingSaveLastTopic).toHaveBeenCalled()
        expect(topics.serverLastTopicId).toBe('5')
        expect(topics.selectTopic).not.toHaveBeenCalled()
    })
})

// The save of a pick leaves half a second after the click, so a sibling
// session's broadcast can arrive after a newer click in this popup.
describe('applyLastTopicPreference vs. a pick still being saved', () => {
    const pick = { creativeId: '42', topicId: '3' }

    function expectPickKept(topics) {
        expect(topics.selectTopic).not.toHaveBeenCalled()
        expect(topics.cancelPendingSaveLastTopic).not.toHaveBeenCalled()
        expect(topics._pendingPick).toBe(pick)
        expect(topics.serverLastTopicId).toBe('3')
        // The broadcast is still what the server holds until the pick lands,
        // and the reload after the save shows whichever of the two it kept.
        expect(topics.lastKnownRemoteTopicIdFor('42')).toBe('5')
        expect(topics.deferredLastTopicReconciliations.has('42')).toBe(true)
    }

    test('keeps a pick whose save is still queued', () => {
        const topics = setup({ _pendingPick: pick, _saveLastTopicTimer: 7, serverLastTopicId: '3' })
        applyLastTopicPreference(topics, { newTopicId: '5', allMessages: false })
        expectPickKept(topics)
    })

    test('keeps a pick whose save is in flight', () => {
        const topics = setup({ _pendingPick: pick, serverLastTopicId: '3' })
        claim(topics, 's.1.a', { topicId: '3' })
        applyLastTopicPreference(topics, { newTopicId: '5', allMessages: false })
        expectPickKept(topics)
    })

    test('keeps a pick made on a linked shell of the stream', () => {
        const shellPick = { creativeId: '9', topicId: '3' }
        const topics = setup({
            _pendingPick: shellPick, _saveLastTopicTimer: 7, serverLastTopicId: '3',
            effectiveCreativeIdFor: () => '42',
        })
        applyLastTopicPreference(topics, { newTopicId: '5', allMessages: false })
        expect(topics.selectTopic).not.toHaveBeenCalled()
        expect(topics._pendingPick).toBe(shellPick)
    })

    test('follows when the save of the pick was refused', () => {
        const topics = setup({ _pendingPick: pick, _saveLastTopicTimer: undefined, serverLastTopicId: '3' })
        applyLastTopicPreference(topics, { newTopicId: '5', allMessages: false })
        expect(topics.selectTopic).toHaveBeenCalledWith('5', { pick: false, persist: false })
        expect(topics._pendingPick).toBeNull()
        expect(topics.deferredLastTopicReconciliations.size).toBe(0)
    })

    test('follows when only an acknowledged save or another stream is outstanding', () => {
        const topics = setup({ _pendingPick: pick, serverLastTopicId: '3' })
        claim(topics, 's.1.a', { topicId: '3' })
        topics.acknowledgedPendingSelfEchoes.add('s.1.a')
        claim(topics, 's.2.a', { creativeId: '77', topicId: '8' })
        applyLastTopicPreference(topics, { newTopicId: '5', allMessages: false })
        expect(topics.selectTopic).toHaveBeenCalledWith('5', { pick: false, persist: false })
    })

    test('follows when the pending pick belongs to another creative', () => {
        const topics = setup({
            _pendingPick: { creativeId: '77', topicId: '8' }, _saveLastTopicTimer: 7, serverLastTopicId: '3',
        })
        applyLastTopicPreference(topics, { newTopicId: '5', allMessages: false })
        expect(topics.selectTopic).toHaveBeenCalledWith('5', { pick: false, persist: false })
    })
})

describe('handleLastTopicChanged', () => {
    test('a retired save only advances the revision high-water mark', () => {
        const topics = setup()
        topics.retiredSelfEchoSequenceHighWaters.set('s', 3)
        handleLastTopicChanged(topics, { client_id: 's.2.x', last_topic_id: 5, last_topic_revision: [1, 9] })
        expect(topics.highestLastTopicRevisions.get('42')).toEqual([1, 9])
        expect(topics.serverLastTopicId).toBe('')
    })

    test('our own echo settles its claim on the claimed stream and retries reconciliation', () => {
        const topics = setup()
        claim(topics, 's.1.a', { creativeId: '77' })
        handleLastTopicChanged(topics, { client_id: 's.1.a', last_topic_id: 5, last_topic_revision: [1, 2] })
        expect(topics.lastKnownRemoteTopicIdFor('77')).toBe('5')
        expect(topics.retryDeferredLastTopicReconciliation).toHaveBeenCalledWith('77')
        expect(topics.selectTopic).not.toHaveBeenCalled()
    })

    test('an echo older than the observed revision does not move the baseline', () => {
        const topics = setup()
        topics.observeLastTopicRevision('42', [1, 5])
        claim(topics, 's.1.a')
        handleLastTopicChanged(topics, { client_id: 's.1.a', last_topic_id: 5, last_topic_revision: [1, 2] })
        expect(topics.lastKnownRemoteTopicIdFor('42')).toBeUndefined()
        expect(topics.retryDeferredLastTopicReconciliation).toHaveBeenCalledWith('42')
    })

    test('an orphaned echo yields to a newer pending pick in this tab', () => {
        window.name = `${LAST_TOPIC_SAVE_WINDOW_NAME_PREFIX}tab`
        const topics = setup()
        topics.reloadTopicSelection.hasPendingPickFor.mockReturnValue(true)
        handleLastTopicChanged(topics, { client_id: 'tab.1.a', last_topic_id: 5 })
        expect(topics.selectTopic).not.toHaveBeenCalled()
        expect(topics.retryDeferredLastTopicReconciliation).toHaveBeenCalled()
    })

    test('an orphaned echo without a newer pick is reflected without a new save', () => {
        window.name = `${LAST_TOPIC_SAVE_WINDOW_NAME_PREFIX}tab`
        const topics = setup()
        handleLastTopicChanged(topics, { client_id: 'tab.1.a', last_topic_id: 5 })
        expect(topics.selectTopic).toHaveBeenCalledWith('5', { pick: false, persist: false })
    })

    test('a stale broadcast from another session is ignored', () => {
        const topics = setup()
        topics.observeLastTopicRevision('42', [1, 5])
        handleLastTopicChanged(topics, { client_id: 'other.1.a', last_topic_id: 5, last_topic_revision: [1, 4] })
        expect(topics.serverLastTopicId).toBe('')
        expect(topics.selectTopic).not.toHaveBeenCalled()
    })

    test('a sibling session update becomes the preference', () => {
        const topics = setup()
        handleLastTopicChanged(topics, { client_id: 'other.1.a', last_topic_all_messages: true })
        expect(topics._explicitAllMessagesSelection).toBe(true)
        expect(topics.selectTopic).toHaveBeenCalledWith('', { pick: false, persist: false })
    })
})
