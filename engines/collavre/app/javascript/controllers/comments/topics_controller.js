import { Controller } from "@hotwired/stimulus"
import PopupToggleGuard from '../../lib/popup_toggle_guard'
import TopicSelectionRestoreState from './topics/selection_restore_state'
import ReloadTopicSelection from './topics/reload_topic_selection'
import LastTopicSave, { saveLastTopicWithTimeout } from './topics/last_topic_save'
import LastTopicSaveOrderState from './topics/save_order_state'
import LastTopicSelfEchoState from './topics/self_echo_state'
import SelfEchoClaims from './topics/self_echo_claims'
import SelfEchoOrdering, { isLastTopicSaveFromThisTab } from './topics/self_echo_ordering'
import { loadArchive } from './topics/deferred_archive'
import { fetchTopicSnapshot, applyTopicSnapshot } from './topics/topic_snapshot'
import { topicStripHtml, TOPIC_BATCH_SIZE } from './topics/topic_chip_html'
import { captureCronMessageDrafts, restoreCronMessageDrafts } from './topics/cron_message_drafts'
import * as unread from './topics/unread_counts'
import * as scroll from './topics/topic_scroll'
import * as dragDrop from './topics/topic_drag_drop'
import * as mutations from './topics/topic_mutation_actions'
import * as creation from './topics/topic_creation_actions'
import * as topicListPopup from './topics/topic_list_popup'
import * as inputs from './topics/topic_inline_inputs'
import * as listUpdates from './topics/topic_list_updates'
import * as sources from './topics/selection_sources'
import { handleTopicNotification } from './topics/topic_broadcast'
import { handleLastTopicChanged } from './topics/last_topic_broadcast'
import { reconcileLastTopicSnapshot } from './topics/last_topic_snapshot'
import * as subTopics from './topics/sub_topics'
import * as subTopicList from './topics/sub_topic_list_popup'
import { topicI18n } from './topics/topic_i18n'
import * as selectionActions from './topic_selection_actions'
import * as subscription from './topic_subscription'
import * as saveActions from './topic_save_actions'

// Orchestrates the topic strip of the comments popup. The controller owns the
// topic caches, the selection and its persistence, and the TopicsChannel
// subscription; rendering, drag & drop, REST actions, unread counts, the
// topic-list popup and the self-echo claim bookkeeping live in ./topics/*.
// Methods other controllers, views or tests call stay on the controller,
// most of them as one-line delegations into those modules.
export default class extends Controller {
    static targets = ["list", "creationContainer", "topicListButton", "subTopicCrumb", "countRow"]

    get selectionState() { return this._selectionState ||= new TopicSelectionRestoreState() }

    get saveOrderState() {
        return this._saveOrderState || (this._saveOrderState = new LastTopicSaveOrderState())
    }

	get lastTopicSave() {
		return this._lastTopicSave || (this._lastTopicSave = new LastTopicSave(this))
	}

    get selfEchoState() {
        return this._selfEchoState || (this._selfEchoState = new LastTopicSelfEchoState())
    }

    // Keep the controller's existing internal surface while the state itself is
    // owned by focused collaborators. Existing lifecycle paths intentionally
    // inspect these values while a request is in flight.
    get _explicitAllMessagesSelection() {
        return this.selectionState.explicitAllMessagesSelection
    }

    set _explicitAllMessagesSelection(value) {
        this.selectionState.explicitAllMessagesSelection = value
    }

    get _pendingPick() {
        return this.selectionState.pendingPick
    }

    set _pendingPick(value) {
        this.selectionState.pendingPick = value
    }

    get _pickCreativeId() {
        return this.selectionState.pickCreativeId
    }

    set _pickCreativeId(value) {
        this.selectionState.pickCreativeId = value
    }

    get _pickTopicId() {
        return this.selectionState.pickTopicId
    }

    set _pickTopicId(value) {
        this.selectionState.pickTopicId = value
    }

    get _saveLastTopicTimer() {
        return this.saveOrderState.timer
    }

    set _saveLastTopicTimer(value) {
        this.saveOrderState.timer = value
    }

    connect() {
        this.reloadTopicSelection = new ReloadTopicSelection(this)
        this.dnd = dragDrop.registerTopicDragDrop(this)
        this.topics = []
        this.canManageTopics = false
        this.canCreateTopic = false
        this.canSetPrimaryAgent = false
        this.subscribedCreativeId = null
        this.topicsSubscription = null
        this._loadTopicsVersion ||= 0
        this._unreadCountsOverlay = null
        this._topicScrollFrame = null
        this._topicScrollInterrupted = false
        this._topicScrollInterruptionVersion ||= 0
        this._explicitAllMessagesSelection ??= false
        // Initial load if creativeId is available (e.g. from dataset if set server-side)
        if (this.creativeId && this.element.dataset.docked !== 'true') {
            this.loadTopics()
            this.subscribe()
        }
        this.handleNewMessage = this.handleNewMessage.bind(this)
        this.handleTopicMoved = this.handleTopicMoved.bind(this)
        this.handleTopicListClose = this.handleTopicListClose.bind(this)
        this.handleTopicScrollInput = this.handleTopicScrollInput.bind(this)
        window.addEventListener('comments--topics:new-message', this.handleNewMessage)
        window.addEventListener('collavre:topic-moved', this.handleTopicMoved)
        this.element.addEventListener('topic-list:close', this.handleTopicListClose)
        this.listTarget.addEventListener('wheel', this.handleTopicScrollInput, { passive: true })
        this.listTarget.addEventListener('touchstart', this.handleTopicScrollInput, { passive: true })
    }

    disconnect() {
        this.dnd?.destroy()
        this.cancelProgrammaticScroll()
        window.removeEventListener('comments--topics:new-message', this.handleNewMessage)
        window.removeEventListener('collavre:topic-moved', this.handleTopicMoved)
        this.element.removeEventListener('topic-list:close', this.handleTopicListClose)
        this.listTarget.removeEventListener('wheel', this.handleTopicScrollInput)
        this.listTarget.removeEventListener('touchstart', this.handleTopicScrollInput)
        this._loadTopicsVersion += 1
        unread.cancelUnreadCountRefresh(this)
        this.unsubscribe()
    }

    onPopupOpened({ creativeId }) {
        this.cancelProgrammaticScroll()
        this._topicScrollInterrupted = false
        this._popupClosed = false
        const previousCreativeId = this.creativeIdValue
        this.creativeIdValue = creativeId
        // Clear stale cached state from the previous creative — otherwise
        // chat-context autofill (command_menu) reads stale values during the
        // window between popup switch and the new topics fetch completing.
        // form_controller's currentTopicId is cleared upstream in
        // popup_controller.notifyChildControllers; here we clear our own
        // mainTopicId (read directly as the autofill fallback) and the cached
        // effective_creative_id. loadTopics() repopulates both.
        delete this.element.dataset.effectiveCreativeId
        this.mainTopicId = null
        // Switching creatives reuses this instance without an onPopupClosed
        // (popup_controller._navigateToEntry calls open()/openForCreative()
        // again), so unread marks from the previous creative would badge the new
        // creative's archived toggle — and never clear, since those ids are not
        // among its topics. Only on an actual switch, though: a docked chat
        // re-opens the *same* creative when a workspace-sync event carries a
        // highlightId (popup_controller.handleCreativeClick), and these marks are
        // transient — loadTopics() cannot rebuild them.
        if (String(previousCreativeId || '') !== String(creativeId || '')) {
            this.topicLimit = TOPIC_BATCH_SIZE
            this.showingArchived = false
            this.archiveDeferred = false
            this.archivedWithNewMessages.clear()
            this._explicitAllMessagesSelection = false
            // Scoped to the creative it was archived in; a topic id from another
            // creative must not veto this one's restored selection.
            this.archivedAwayTopicId = null
        }
        // Do not prune retained claims until loadTopics() has resolved this
        // requested creative to its effective stream id. A linked shell and
        // its origin use the same TopicsChannel stream, but only the response
        // tells us that after this cached value has been cleared.
        // Direct history navigation replaces the subscription without firing
        // onPopupClosed(). Keep claims until loadTopics() can resolve whether
        // this requested creative shares the previous effective stream.
        this.subscribe({ preservePendingSelfEchoes: true })
        return this.loadTopics()
    }

    onPopupClosed() {
        this.cancelProgrammaticScroll()
        this._popupClosed = true
        this.selfEchoClaims.releaseAcknowledged()
        this.selfEchoClaims.markPossiblyMissed()
        this._loadTopicsVersion += 1
        unread.cancelUnreadCountRefresh(this)
        // The same creative can reopen before an in-flight save broadcasts.
        // Keep that save's claim so its delayed echo remains recognisable on
        // the replacement subscription; a different creative clears it when
        // it opens.
        this.unsubscribe({ preservePendingSelfEchoes: true })
        this.creativeIdValue = null
        this.topics = []
        this.mainTopicId = null
        this._explicitAllMessagesSelection = false
        this.archivedWithNewMessages.clear()
        this.archivedAwayTopicId = null
        delete this.element.dataset.effectiveCreativeId
    }

    // Archived topics still accept messages, but their chips only exist in the
    // DOM while the archived section is expanded. Remember which ones have
    // unread traffic so the badge can live on the collapsed toggle and survive
    // re-renders. Created lazily: a docked controller can receive popup
    // lifecycle callbacks before connect() has run.
    get archivedWithNewMessages() {
        if (!this._archivedWithNewMessages) this._archivedWithNewMessages = new Set()
        return this._archivedWithNewMessages
    }

    // list_controller asks this before appending a live message to All Messages:
    // CommentsController#index leaves archived-topic comments out of that view,
    // so a stream must not put one there either.
    isArchivedTopic(id) {
        if (!id) return false
        return (this.archivedTopics || []).some(t => String(t.id) === String(id))
    }

    applyArchiveTransition(action, topic) { listUpdates.applyArchiveTransition(this, action, topic) }

    pruneArchivedBadges() { listUpdates.pruneArchivedBadges(this) }

    get creativeId() {
        if (this.creativeIdValue) return this.creativeIdValue

        // Fallback: Check dataset (updated by popup controller)
        if (this.element.dataset.creativeId) return this.element.dataset.creativeId

        // Fallback: URL/DOM checks
        const treeUrl = document.getElementById("creatives")?.getAttribute("data-creatives--tree-url-value")
        if (treeUrl) {
            const urlParams = new URLSearchParams(treeUrl.split('?')[1]);
            return urlParams.get('parent_id') || urlParams.get('id');
        }
        const match = window.location.pathname.match(/\/creatives\/(\d+)/)
        return match ? match[1] : null
    }

    // TopicsChannel and update_last_topic both resolve linked shells through
    // effective_origin. Before a response provides that id, the requested id
    // is the best available stream key. A shell that has already loaded keeps
    // its resolved stream across a close/reopen, so an acknowledgement arriving
    // before the replacement load can still tell that its echo is receivable.
    get effectiveCreativeId() {
        return this.element.dataset.effectiveCreativeId || this.effectiveCreativeIdFor(this.creativeId)
    }

    // A pending pick records the shell rendered in the popup, while channel
    // claims are keyed by the origin stream. Resolve both through the cached
    // mapping before comparing them so a linked-shell replacement keeps a newer
    // pick ahead of an orphaned echo from the previous controller.
    effectiveCreativeIdFor(creativeId) {
        return this.knownEffectiveCreativeIds.get(String(creativeId)) || creativeId
    }

    async loadTopics() {
        if (!this.creativeId) return

        const version = ++this._loadTopicsVersion
        this._unreadCountsOverlay = null
        const selectionEpoch = this.selectionEpoch
        // A response can carry a snapshot produced before a save, while that
        // save's HTTP response reaches us before the snapshot is processed.
        // Remember which local saves had been acknowledged when this load
        // started so their retained claims can still outrank that older view.
        const acknowledgedSaveVersion = this.saveAcknowledgementVersion
        this.activeLoadAcknowledgementVersions.set(version, acknowledgedSaveVersion)
        const creativeId = this.creativeId
        // Clear stale topics from previous creative to prevent name-based
        // dedupe in handleTopicMessage from blocking valid broadcasts
        this.topics = []

        try {
            const data = await fetchTopicSnapshot(this, creativeId, version)
            if (data && version === this._loadTopicsVersion) {
                applyTopicSnapshot(this, data, version)
                const effectiveCreativeId = data.effective_creative_id
                    ? String(data.effective_creative_id)
                    : String(this.creativeId)
                this.knownEffectiveCreativeIds.set(String(creativeId), effectiveCreativeId)
                const snapshotTopicId = data.last_topic_id ? String(data.last_topic_id) : ""
                const snapshotAllMessages = data.last_topic_all_messages === true
                const snapshotTopicRevision = this.normalizeLastTopicRevision(data.last_topic_revision)
                this.element.dataset.effectiveCreativeId = effectiveCreativeId
                this.remapPendingSelfEchoesForCreative(creativeId, effectiveCreativeId)
                this.releaseAcknowledgedPendingSelfEchoesOutside(effectiveCreativeId)
                const { skipLastTopicReconciliation, keepEmptySelection } = reconcileLastTopicSnapshot(this, {
                    creativeId,
                    effectiveCreativeId,
                    selectionEpoch,
                    acknowledgedSaveVersion,
                    snapshotTopicId,
                    snapshotAllMessages,
                    snapshotTopicRevision,
                })
                // The archive guard only has to outlive the sources that still
                // name the topic. Test the effective selection, not just the
                // preference: an unchanged ?topic_id= outranks it in the getter,
                // so keying on serverLastTopicId would drop the guard while the
                // URL was still pointing at the archived topic. Once nothing
                // names it, a later reselection is honoured normally.
                if (this.archivedAwayTopicId && String(this.currentTopicId) !== this.archivedAwayTopicId) {
                    this.archivedAwayTopicId = null
                }
                Object.assign(this, sources.reservedTopics(data))
                // Expose effective origin id so chat-context autofill (slash commands)
                // and any other consumer can target the same creative the server uses
                // (linked creatives resolve params[:creative_id] through effective_origin).
                // Migrate localStorage to server if server has no value. An
                // unresolved revisioned save must not turn its retained local
                // selection into another PATCH while reconciliation is deferred.
                if (!skipLastTopicReconciliation) {
                    this.migrateLocalStorage({ keepEmptySelection })
                }

                this.renderTopics(this.topics, this.canManageTopics, this.canCreateTopic, this.canSetPrimaryAgent, creativeId)
                unread.clearSelectionBadge(this, this.currentTopicId)
                if (!skipLastTopicReconciliation) {
                    this.restoreSelection({ keepEmptySelection })
                }
                this.refreshOpenTopicListPopup()
            }
        } catch (e) {
            console.error("Failed to load topics", e)
            throw e
        } finally {
            this.activeLoadAcknowledgementVersions.delete(version)
            this.discardSettledSelfEchoesNoLongerNeeded()
        }
    }

    restoreSelection(...args) { return selectionActions.restoreSelection(this, ...args) }
    revealArchivedTopic(id) { return selectionActions.revealArchivedTopic(this, id) }

    renderTopics(topics, canManage = false, canCreateTopic = canManage, canSetPrimaryAgent = canManage, sourceCreativeId = this._topicsCreativeId || this.creativeId) {
        const cronMessageDrafts = captureCronMessageDrafts(this.listTarget)
        // Preserve the live Stimulus targets and count when rebuilding the strip.
        const attention = this.listTarget.querySelector('.topic-attention')
        this.listTarget.innerHTML = topicStripHtml(this, topics, { canManage, canSetPrimaryAgent })
        if (attention) this.listTarget.prepend(attention)
        restoreCronMessageDrafts(this.listTarget, cronMessageDrafts)
        // Which creative the chips now on screen belong to. A click can only
        // ever be about this one, whatever this.creativeId has since become.
        this._renderedCreativeId = sourceCreativeId
        this._topicsCreativeId = sourceCreativeId

        // The create button lives outside the scrolling strip so it stays reachable
        // without horizontal scrolling, no matter how many topics there are.
        inputs.renderCreationContainer(this, canCreateTopic)
        subTopicList.afterStripRender(this)
    }

    // --- Server actions (./topics/topic_mutation_actions, ./topics/topic_creation_actions)

    saveTopicOrder(topicIds) { return mutations.saveTopicOrder(this, topicIds) }
    deleteTopic(event) { return mutations.deleteTopic(this, event) }
    archiveTopic(event) { return mutations.archiveTopic(this, event) }
    unarchiveTopic(event) { return mutations.unarchiveTopic(this, event) }
    updateTopic(topicId, name) { return mutations.updateTopic(this, topicId, name) }
    createTopic(name, options) { return creation.createTopic(this, name, options) }

    createTopicAndMoveComments(commentIds, topicName = null) {
        return creation.createTopicAndMoveComments(this, commentIds, topicName)
    }

    createTopicWithAgent(agent) { return creation.createTopicWithAgent(this, agent) }
    clearTopicPrimaryAgent(event) { return creation.clearTopicPrimaryAgent(this, event) }
    setTopicPrimaryAgent(topicId, agent) { return creation.setTopicPrimaryAgent(this, topicId, agent) }
    startTopicFromQuote(text) { return creation.createTopicFromQuote(this, text) }

    // --- Sub-topics (./topics/sub_topics)

    startSubTopic(commentId, quote, options) { return subTopics.startSubTopic(this, commentId, quote, options) }

    // --- Drag & drop (./topics/topic_drag_drop)

    handleTopicReorderDrop(drop) { return dragDrop.handleTopicReorderDrop(this, drop) }

    showMoreTopics() {
        this.topicLimit = (this.topicLimit || TOPIC_BATCH_SIZE) + TOPIC_BATCH_SIZE
        this.renderTopics(this.topics, this.canManageTopics, this.canCreateTopic, this.canSetPrimaryAgent)
    }

    toggleArchivedTopics(event) {
        listUpdates.toggleArchivedTopics(this, event)
        if (this.showingArchived) return loadArchive(this)
    }

    // --- Topic-list popup (./topics/topic_list_popup)

    openTopicListPopup(event) { topicListPopup.openTopicListPopup(this, event) }

    refreshOpenTopicListPopup() { topicListPopup.refreshOpenTopicListPopup(this) }

    get topicListToggleGuard() { return (this._topicListToggleGuard ||= new PopupToggleGuard()) }

    prepareTopicListToggle(event) { topicListPopup.prepareTopicListToggle(this, event) }

    finishTopicListToggle(event) { this.topicListToggleGuard.finish(event) }

    cancelTopicListToggle(event = {}) { this.topicListToggleGuard.cancel(event) }

    handleTopicListClose(event) {
        if (!subTopicList.handleSubTopicListClose(this, event)) topicListPopup.setTopicListButtonExpanded(this, false)
    }

    // The "↳ N" badge of a chip: every pointer and click event on it
    // (./topics/sub_topic_list_popup).
    subTopicListBadge(event) { if (subTopicList.handleBadgeEvent(this, event)) unread.scheduleUnreadCountRefresh(this) }

    // --- Unread counts (./topics/unread_counts)

    countRowTargetConnected(row) { this.visibleCounts?.observer.observe(row) }
    countRowTargetDisconnected(row) { this.visibleCounts?.remove(row) }
    scheduleUnreadCountRefresh(visibleOnly = false) { unread.scheduleUnreadCountRefresh(this, visibleOnly) }
    refreshUnreadCounts() { return unread.refreshUnreadCounts(this) }

    handleNewMessage(event) { listUpdates.handleNewMessage(this, event) }

    clearNewMessageBadge(topicId) { listUpdates.clearNewMessageBadge(this, topicId) }

    // --- Inline creation and rename inputs (./topics/topic_inline_inputs)

    openTopicInputFromShortcut(event) { inputs.openTopicInputFromShortcut(this, event) }

    showInput(event) { inputs.showInput(this, event) }

    resetInput() { inputs.resetInput(this) }

    handleInputKey(event) { inputs.handleInputKey(this, event) }

    showEditInput(topicEl, topicId) { inputs.showEditInput(this, topicEl, topicId) }

    handleEditKey(event) { inputs.handleEditKey(this, event) }

    cancelEdit(event) { inputs.cancelEdit(this, event) }

    select(event) { return selectionActions.select(this, event) }
    selectTopic(...args) { return selectionActions.selectTopic(this, ...args) }
    changeDetail(...args) { return selectionActions.changeDetail(this, ...args) }
    updateSelectionUI(...args) { return selectionActions.updateSelectionUI(this, ...args) }

    scrollToActiveTopic() {
        const activeEl = this.listTarget.querySelector('.topic-tag.active')
        if (activeEl) this.scrollTopicIntoView(activeEl)
    }

    scrollTopicIntoView(topic) { scroll.scrollTopicIntoView(this, topic) }

    cancelProgrammaticScroll() { scroll.cancelProgrammaticScroll(this) }

    handleTopicScrollInput() { scroll.interruptProgrammaticScroll(this) }

    handleTopicMoved(event) { return selectionActions.handleTopicMoved(this, event) }

    // Priority: overrideTopicId (one-shot, set by deep-link) → URL topic_id → serverLastTopicId.
    // See ./topics/selection_sources.
    get currentTopicId() {
        return sources.visibleTopicIdOf(this)
    }

    get hasDeepLinkSelection() {
        return sources.hasDeepLinkSelection(this)
    }

    fallbackFromRemovedTopic(topicId) { return selectionActions.fallbackFromRemovedTopic(this, topicId) }

    setOverrideTopicId(id) {
        this.overrideTopicId = id ? String(id) : ""
    }

    clearOverrideTopicId() {
        this.overrideTopicId = undefined
    }

    set currentTopicId(id) {
        this.applySelection(id)
    }

    applySelection(...args) { return selectionActions.applySelection(this, ...args) }
    restoresSavedPreference(id) { return selectionActions.restoresSavedPreference(this, id) }

    // Bumped on every selection so an in-flight loadTopics() can tell whether
    // its answer predates a pick the user has since made.
    get selectionEpoch() {
        return this.selectionState.epoch
    }

    set selectionEpoch(value) {
        this.selectionState.epoch = value
    }

    // Did a pick land after the load at `epoch` started, or is there still an
    // unsaved pick about the creative that load describes? A later load can
    // begin before the pick's debounce lands, so request age alone cannot tell
    // whether its answer predates the pick. The strip the click landed on,
    // not by this.creativeId — onPopupOpened assigns that synchronously before
    // the fetch, so a click on the outgoing creative's chips already carries the
    // incoming id. The rendered strip is what the user was actually looking at.
    //
    // An empty pick (All Messages) names no topic to match against the response,
    // and its provenance is the only thing that distinguishes it from a click on
    // a stale strip — so it rests on that test alone. A named pick is checked
    // against the topics too: one whose topic the response does not list was
    // made against a strip that predates a delete, and keeping it would fail the
    // lookup in restoreSelection() and persist Main in its place.
    pickOutranks(epoch, creativeId, topics, archivedTopics) {
        return this.selectionState.outranks(epoch, creativeId, topics, archivedTopics)
    }

    debounceSaveLastTopic(id) { return saveActions.debounceSaveLastTopic(this, id) }
    cancelPendingSaveLastTopic() { return saveActions.cancelPendingSaveLastTopic(this) }
    flushSaveLastTopic(...args) { return saveActions.flushSaveLastTopic(this, ...args) }
    newLastTopicSaveClientId() { return saveActions.newLastTopicSaveClientId(this) }

    saveLastTopicWithTimeout(creativeId, topicId, clientId) {
        return saveLastTopicWithTimeout(creativeId, topicId, clientId)
    }

    // --- Self-echo claims (./topics/self_echo_claims, ./topics/self_echo_ordering)
    //
    // Ids of saves this client has made and not yet seen come back. The echo of
    // our own save is not news: it names what we already asked for, and by the
    // time it arrives the user may have picked something else — applying it
    // then reverts the newer pick and persists the older topic over it.

    get selfEchoClaims() {
        return this._selfEchoClaims || (this._selfEchoClaims = new SelfEchoClaims(this))
    }

    get selfEchoOrdering() {
        return this._selfEchoOrdering || (this._selfEchoOrdering = new SelfEchoOrdering(this))
    }

    consumeSelfEcho(clientId, lastTopicRevision) { return this.selfEchoClaims.consume(clientId, lastTopicRevision) }

    releasePendingSelfEcho(clientId) { return this.selfEchoClaims.release(clientId) }

    retirePendingSelfEcho(clientId) { return this.selfEchoClaims.retire(clientId) }

    isRetiredSelfEcho(clientId) { return this.selfEchoClaims.isRetired(clientId) }

    acknowledgePendingSelfEcho(clientId) { this.selfEchoClaims.acknowledge(clientId) }

    scheduleAmbiguousPendingSelfEchoRetirement(clientId) { this.selfEchoClaims.scheduleAmbiguousRetirement(clientId) }

    discardSettledSelfEchoesNoLongerNeeded() { this.selfEchoClaims.discardSettledNoLongerNeeded() }

    releaseAcknowledgedPendingSelfEchoesOutside(effectiveCreativeId) {
        this.selfEchoClaims.releaseAcknowledgedOutside(effectiveCreativeId)
    }

    remapPendingSelfEchoesForCreative(requestedCreativeId, effectiveCreativeId) {
        this.selfEchoClaims.remapForCreative(requestedCreativeId, effectiveCreativeId)
    }

    isLastTopicSaveFromThisTab(clientId) { return isLastTopicSaveFromThisTab(clientId) }

    latestPendingSelfEchoTopicIdFor(creativeId, snapshotTopicId, acknowledgedSaveVersion, snapshotTopicRevision) {
        return this.selfEchoOrdering.latestTopicIdFor(creativeId, snapshotTopicId, acknowledgedSaveVersion, snapshotTopicRevision)
    }

    pendingPickWasSupersededWhileClosed(creativeId, snapshotTopicId, snapshotTopicRevision) {
        return this.selfEchoOrdering.pendingPickWasSupersededWhileClosed(creativeId, snapshotTopicId, snapshotTopicRevision)
    }

    hasUnacknowledgedRevisionedSaveFor(creativeId, snapshotTopicRevision) {
        return this.selfEchoOrdering.hasUnacknowledgedRevisionedSaveFor(creativeId, snapshotTopicRevision)
    }

    // State aliases. The claim state is owned by LastTopicSelfEchoState and the
    // save ordering state by LastTopicSaveOrderState; LastTopicSave, the claim
    // modules and the specs read it through these names.
    get pendingSelfEchoes() { return this.selfEchoState.pendingIds }
    get pendingSelfEchoCreativeIds() { return this.selfEchoState.creativeIds }
    get pendingSelfEchoTopicIds() { return this.selfEchoState.topicIds }
    get pendingSelfEchoPreviousTopicIds() { return this.selfEchoState.previousTopicIds }
    get pendingSelfEchoAcknowledgementVersions() { return this.selfEchoState.acknowledgementVersions }
    get pendingSelfEchoRemoteRevisions() { return this.selfEchoState.remoteRevisions }
    // A successful response proves the request committed (see SelfEchoClaims#acknowledge).
    get acknowledgedPendingSelfEchoes() { return this.selfEchoState.acknowledgedIds }
    // Echoes normally remove their claims. A short-lived tombstone retains the
    // save order for GETs already in progress when the echo arrived.
    get settledSelfEchoes() { return this.selfEchoState.settledIds }
    // In flight when the popup unsubscribed (see SelfEchoClaims#markPossiblyMissed).
    get possiblyMissedPendingSelfEchoes() { return this.selfEchoState.possiblyMissedIds }
    // In flight when Action Cable disconnected (see SelfEchoClaims#handleSubscriptionDisconnected).
    get possiblyMissedPendingSelfEchoesDuringDisconnect() { return this.selfEchoState.possiblyMissedDuringDisconnectIds }
    get ambiguousPendingSelfEchoRetirements() { return this.selfEchoState.ambiguousRetirementTimers }
    get retiredSelfEchoSequenceHighWaters() { return this.selfEchoState.retiredSequenceHighWaters }

    // The last preference observed from the server is the baseline for a save.
    // It belongs to an effective creative stream: a controller can move between
    // creatives before the next fetch resolves, and one stream's preference is
    // never evidence about another stream.
    get lastKnownRemoteTopicId() { return this.lastKnownRemoteTopicIdFor(this.effectiveCreativeId) }
    set lastKnownRemoteTopicId(value) { this.setLastKnownRemoteTopicId(this.effectiveCreativeId, value) }
    lastKnownRemoteTopicIdFor(creativeId) { return this.saveOrderState.lastKnownTopicIdFor(creativeId) }
    setLastKnownRemoteTopicId(creativeId, value) { this.saveOrderState.setLastKnownTopicId(creativeId, value) }
    get lastKnownRemoteTopicIds() { return this.saveOrderState.lastKnownRemoteTopicIds }
    // Action Cable is ordered only within a connection. A delayed older message
    // can therefore arrive after a newer GET, response, or broadcast. Keep the
    // server-issued revision per effective stream and never apply it backward.
    observeLastTopicRevision(creativeId, revision) { return this.saveOrderState.observeRevision(creativeId, revision) }
    get highestLastTopicRevisions() { return this.saveOrderState.highestRevisions }
    // The server resolves TopicsChannel subscriptions for linked shells to their
    // origin stream. Keep that result separately from the popup-scoped dataset:
    // the latter is deliberately cleared while a replacement load is pending.
    get knownEffectiveCreativeIds() { return this.saveOrderState.knownEffectiveCreativeIds }
    // The preference row id distinguishes a record recreated after clearing the
    // selection; the per-row revision orders saves made while it exists. Together
    // they are a server-issued ordering token, rather than an inference from a
    // topic id that can repeat in an ABA change (Main -> Alpha -> Main).
    normalizeLastTopicRevision(value) { return this.saveOrderState.normalizeRevision(value) }
    get activeLoadAcknowledgementVersions() { return this.saveOrderState.activeLoadAcknowledgementVersions }
    get saveAcknowledgementVersion() { return this.saveOrderState.acknowledgementVersion }
    set saveAcknowledgementVersion(value) { this.saveOrderState.acknowledgementVersion = value }

    isPersistedAllMessagesSelection(topicId, allMessages) {
        return !topicId && allMessages === true
    }

    get deferredLastTopicReconciliations() {
        return this.saveOrderState.deferredReconciliations
    }

    retryDeferredLastTopicReconciliation(creativeId) { return saveActions.retryDeferredLastTopicReconciliation(this, creativeId) }

    // Bumped for an individual stream when that stream is permanently gone. A
    // popup can temporarily subscribe to another creative, so invalidating that
    // subscription must not prevent a queued save for the original stream from
    // claiming its own echo when the user returns to it.
    subscriptionGenerationFor(creativeId) {
        return this.saveOrderState.subscriptionGenerationFor(creativeId)
    }

    get subscriptionGenerations() {
        return this.saveOrderState.subscriptionGenerations
    }

    migrateLocalStorage(...args) { return subscription.migrateLocalStorage(this, ...args) }
    subscribe(...args) { return subscription.subscribe(this, ...args) }
    unsubscribe(...args) { return subscription.unsubscribe(this, ...args) }

    handleTopicMessage(data) {
        if (!data) return

        const action = data.action || "created"

        if (handleTopicNotification(this, data)) return

        if (action === "last_topic_changed") {
            handleLastTopicChanged(this, data)
            return
        }

        if (action === "deleted") {
            this.removeTopic(data.topic_id)
            return
        }

        if (action === "updated" && data.topic) {
            this.updateTopicInList(data.topic)
            return
        }

        if (action === "archived" || action === "unarchived") {
            // loadTopics() only refreshes archivedTopics when its fetch resolves,
            // and list_controller routes every incoming stream through
            // isArchivedTopic in the meantime. The broadcast already carries the
            // membership change, so apply it now rather than letting that window
            // route on the old answer.
            this.applyArchiveTransition(action, data.topic || { id: data.topic_id })
            this.loadTopics()
            return
        }

        if (action === "reordered" && data.topic_ids) {
            this.reorderTopicsFromServer(data.topic_ids)
            return
        }

        if (!data.topic) return

        const topics = this.topics || []
        const existsById = topics.some((topic) => String(topic.id) === String(data.topic.id))
        if (existsById) return
        // Prevent duplicate topic names (e.g. two "Main" topics from race between
        // HTTP loadTopics and WebSocket broadcast)
        const existsByName = data.topic.name && topics.some((topic) => topic.name === data.topic.name)
        if (existsByName) return

        this.topics = [...topics, data.topic]
        // This arrived on the subscription for the creative currently open.
        // Unlike a local re-render of cached topics, it is not about the
        // outgoing creative whose strip may still be on screen during a switch.
        this.renderTopics(
            this.topics,
            this.canManageTopics,
            this.canCreateTopic,
            this.canSetPrimaryAgent,
            this.creativeId
        )

        // Auto-select the new topic if created by the current user
        const currentUserId = document.body.dataset.currentUserId
        if (data.user_id && currentUserId && String(data.user_id) === String(currentUserId)) {
            this.reloadTopicSelection.remember(data.topic.id)
            this.selectTopic(String(data.topic.id))
        } else {
            this.restoreSelection()
        }
    }

    reorderTopicsFromServer(topicIds) { listUpdates.reorderTopicsFromServer(this, topicIds) }

    updateTopicInList(updatedTopic) { listUpdates.updateTopicInList(this, updatedTopic) }

    removeTopic(topicId) { listUpdates.removeTopic(this, topicId) }

    // Localized strings handed down from the ERB partial (./topics/topic_i18n).
    _i18n(key) { return topicI18n(this, key) }
}
