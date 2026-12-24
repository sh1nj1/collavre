import { viewingTopicPayload } from './viewing_topic'
import { createDragDropRegistry } from '../../lib/dnd/registry'
import { getDragKind, readDragData, writeDragData } from '../../lib/dnd/envelope'
import { Controller } from '@hotwired/stimulus'
import { createSubscription } from '../../services/cable'
import { alertDialog } from '../../lib/utils/dialog'
import PopupToggleGuard from '../../lib/popup_toggle_guard'
import ParticipantRefresh from '../../comments/participant_refresh'
import { userMenuLabels } from '../../comments/user_menu'
import * as participants from './participant_display'
import * as tasks from './presence_tasks'
import * as loading from './participant_loading'

const TYPING_TIMEOUT = 3000
const STREAMING_HEARTBEAT_TIMEOUT = 5000 // Transition streaming → thinking if no heartbeat
const PRESENCE_HEARTBEAT_INTERVAL = 30000

// agent_status values that keep a task registered. thinking/streaming are the
// agent producing output; pending_approval is it paused on a tool approval,
// which is not the end of the task — treating it as idle would drop the task
// and stop the poll, so the status above could never be seen.
const LIVE_AGENT_STATUSES = new Set(['thinking', 'streaming', 'pending_approval'])

export default class extends Controller {
  static targets = ['participants', 'typingIndicator', 'textarea', 'privateCheckbox', 'channelChips', 'scrollRow',
    'addParticipantButton', 'participantListButton']

  connect() {
    this.dnd = createDragDropRegistry({ root: this.element, getKind: getDragKind, readData: readDragData })
    this.dnd.registerDragSource({ selector: '.ai-agent-draggable',
      onDragStart: ({ el, event }) => {
        const user = this.participantsData.find(user => String(user.id) === el.dataset.agentId)
        if (!user) return false
        writeDragData(event.dataTransfer, { kind: 'agent', ids: [user.id],
          payload: { name: user.name, avatar_url: user.avatar_url } })
        event.dataTransfer.effectAllowed = 'copy'
        el.classList.add('dragging')
      },
      onDragEnd: ({ el }) => el.classList.remove('dragging') })
    this.creativeId = null
    this.participantsData = null
    this.canShare = false
    this._participantLoadVersion = 0
    this.currentPresentIds = []
    this.typingUsers = {}
    this.typingTimers = {}
    this.presenceSubscription = null
    this.typingTimeoutHandle = null
    this.activeAgentTasks = {} // { agentId: [taskId, ...] } - ordered, last is most recent
    this.agentStates = {} // { agentId: 'streaming' | 'thinking' }
    this.streamingHeartbeatTimers = {} // { agentId: timeoutHandle }
    this.agentTaskPollHandle = null
    this.hasPresenceConnected = false
    this.presenceHeartbeatHandle = null
    this.participantRefresh = new ParticipantRefresh()
    this.currentUserId = document.body.dataset.currentUserId
    this.selectedTopicId = null
    this.mainTopicId = null
    this.renderedAllTopicIds = null
    this.renderedAllIncludesLegacy = false

    this.handleInput = this.handleInput.bind(this)
    this.handleFocus = this.handleFocus.bind(this)
    this.handleBlur = this.handleBlur.bind(this)
    this.handleTopicChange = this.handleTopicChange.bind(this)
    this.handleRenderedAllTopics = this.handleRenderedAllTopics.bind(this)
    this.handleParticipantListClose = this.handleParticipantListClose.bind(this)

    this.textareaTarget.addEventListener('input', this.handleInput)
    this.textareaTarget.addEventListener('focus', this.handleFocus)
    this.textareaTarget.addEventListener('blur', this.handleBlur)
    this.privateCheckboxTarget?.addEventListener('change', () => this.stoppedTyping())
    this.element.addEventListener('comments--topics:change', this.handleTopicChange)
    this.element.addEventListener('comments--list:rendered-all-topics', this.handleRenderedAllTopics)
    this.element.addEventListener('entity-list:close', this.handleParticipantListClose)
  }

  disconnect() {
    this.dnd?.destroy()
    this.participantRefresh.stop()
    this._participantLoadVersion += 1
    this._closeParticipantListPopup()
    this.unsubscribe()
    this.stopAgentTaskPoll()
    this.clearAllStreamingHeartbeats()
    this.clearTypingTimers()
    this.releaseVisualViewport()
    this.textareaTarget.removeEventListener('input', this.handleInput)
    this.textareaTarget.removeEventListener('focus', this.handleFocus)
    this.textareaTarget.removeEventListener('blur', this.handleBlur)
    this.element.removeEventListener('comments--topics:change', this.handleTopicChange)
    this.element.removeEventListener('comments--list:rendered-all-topics', this.handleRenderedAllTopics)
    this.element.removeEventListener('entity-list:close', this.handleParticipantListClose)
  }

  handleTopicChange(event) {
    this.attentionTopicId = event.detail?.attentionTopicId ?? this.attentionTopicId
    const topicId = event.detail?.topicId
    const nextSelectedTopicId = topicId || null
    const nextMainTopicId = event.detail?.mainTopicId !== undefined ? event.detail.mainTopicId : this.mainTopicId
    const selectionChanged = String(nextSelectedTopicId || '') !== String(this.selectedTopicId || '')

    if (selectionChanged) {
      this.stoppedTyping()
      this.clearTopicIndicators()
    }

    this.selectedTopicId = nextSelectedTopicId
    this.mainTopicId = nextMainTopicId
    if (selectionChanged) {
      this.renderedAllTopicIds = null
      this.renderedAllIncludesLegacy = false
    }

    if (selectionChanged) {
      this.reportViewingTopic()
      this.requestRunningAgents()
    }

    if (topicId) {
      this.refreshChannelChips(topicId)
    } else {
      this.clearChannelChips()
    }
  }

  handleRenderedAllTopics(event) {
    const { creativeId, topicIds, includesLegacy } = event.detail || {}
    if (String(creativeId) !== String(this.creativeId) || this.selectedTopicId) return

    this.renderedAllTopicIds = Array.isArray(topicIds) ? topicIds : []
    this.renderedAllIncludesLegacy = Boolean(includesLegacy)
    this.reportViewingTopic()
  }

  get listController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--list')
  }

  get formController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--form')
  }

  get popupController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--popup')
  }

  onChatWillOpen({ creativeId }) {
    // Navigating the OPEN popup to another creative comes through here, not through
    // onPopupClosed() — PopupController#_navigateToEntry reuses open()/openForCreative().
    // Every piece of agent state below belongs to the chat being left: the poll is keyed
    // on task ids and /tasks/active_statuses answers for any task the user can read, so a
    // carried-over id keeps a foreign task's indicator alive here, and the Stop button it
    // renders cancels a turn in a creative that is no longer on screen.
    if (this.creativeId !== undefined && String(creativeId) !== String(this.creativeId)) {
      this.unsubscribe()
      this.resetAgentActivity()
      this.resetParticipantState()
    }
    this.creativeId = creativeId
  }

  onPopupOpened({ creativeId }) {
    this.onChatWillOpen({ creativeId })
    this.renderedAllTopicIds = null
    this.renderedAllIncludesLegacy = false
    this.loadParticipants(creativeId)
    this.participantRefresh.start(() => this.loadParticipants(this.creativeId, { preserveMenus: true }))
    this.subscribe()
    this.renderParticipants([])
    this.renderTypingIndicator()
    // Bootstrap chips for the topic that is already active when the popup opens.
    // Without this, chips only appear after a `topics:change` event fires
    // (i.e. a topic switch) or after a webhook arrives — leaving the user
    // unable to detach existing channels until something else triggers a paint.
    this.bootstrapChannelChips()
  }

  bootstrapChannelChips() {
    const topicsCtrl = this.application.getControllerForElementAndIdentifier(
      this.element, 'comments--topics'
    )
    const topicId = topicsCtrl?.currentTopicId
    this.selectedTopicId = topicId || null
    this.attentionTopicId = topicsCtrl?.attentionTopicId
    this.mainTopicId = topicsCtrl?.mainTopicId || null
    this.reportViewingTopic()
    if (topicId) {
      this.refreshChannelChips(topicId)
    } else {
      this.clearChannelChips()
    }
  }

  // Everything that describes activity in ONE chat. Leaving that chat — closed, or
  // navigated to another creative with the popup still open — has to drop all of it
  // together: the maps the indicator renders from, the timers that write back into
  // them, and the poll that keeps them alive. Clearing the maps alone would leave the
  // interval and the heartbeat timeouts running for a chat nobody is looking at.
  resetAgentActivity() {
    this.stopAgentTaskPoll()
    this.clearAllStreamingHeartbeats()
    this.clearTypingTimers()
    this.typingUsers = {}
    this.activeAgentTasks = {}
    this.agentStates = {}
    this.syncGlobalAgentTasks()
  }

  // An agent's turns, label, state and heartbeat come down together or not at all.
  // The heartbeat is keyed by agent, so it may only go when the agent itself does —
  // a surviving turn still needs it to degrade to thinking. Three paths remove an
  // agent (idle, Stop, poll); routing them all through here is what keeps them from
  // drifting apart, which is how that heartbeat got dropped early once already.
  dropAgent(agentId) {
    delete this.activeAgentTasks[agentId]
    delete this.typingUsers[agentId]
    delete this.agentStates[agentId]
    this.clearStreamingHeartbeat(agentId)
  }

  // Ends one turn, and the agent with it once nothing is left. A missing taskId means
  // the caller can't say which turn ended, so the agent goes entirely.
  dropAgentTask(agentId, taskId) {
    const tasks = this.activeAgentTasks[agentId]
    if (!tasks) return this.dropAgent(agentId)
    if (taskId) {
      const idx = tasks.indexOf(taskId)
      if (idx !== -1) tasks.splice(idx, 1)
    }
    if (!taskId || tasks.length === 0) this.dropAgent(agentId)
  }

  onPopupClosed() {
    this.unsubscribe()
    this.participantRefresh.stop()
    this.creativeId = null
    this.resetParticipantState()
    this.resetAgentActivity()
    this.renderParticipants([])
    this.renderTypingIndicator()
    this.element.style.removeProperty('--chat-visible-height')
    this.element.style.removeProperty('--chat-visible-top')
    this.element.style.bottom = ''
  }

  resetParticipantState() {
    this.participantRefresh.clearDeadline()
    this._participantLoadVersion += 1
    this._closeParticipantListPopup()
    this.participantsData = null
    this.currentPresentIds = []
    this.canShare = false
    this.renderParticipants([])
  }

  typing() {
    if (!this.presenceSubscription || this.privateCheckboxTarget?.checked) return
    const topicId = this.typingTopicId
    if (!topicId) return

    this.presenceSubscription.perform('typing', { topic_id: topicId })
    this.resetTypingTimeout()
  }

  stoppedTyping() {
    const topicId = this.typingTopicId
    if (this.presenceSubscription && topicId) {
      this.presenceSubscription.perform('stopped_typing', { topic_id: topicId })
    }
    if (this.typingTimeoutHandle) {
      clearTimeout(this.typingTimeoutHandle)
      this.typingTimeoutHandle = null
    }
  }

  requestRunningAgents() {
    if (!this.presenceSubscription || !this.selectedTopicId) return

    this.presenceSubscription.perform('running_agents', { topic_id: this.selectedTopicId })
  }

  loadParticipants(...args) { return loading.loadParticipants(this, ...args) }
  participantHealthState(user, presentIds) { return loading.participantHealthState(this, user, presentIds) }
  userHealthState(...args) { return loading.userHealthState(this, ...args) }
  _isCurrentParticipantLoad(loadVersion, creativeId) { return loading._isCurrentParticipantLoad(this, loadVersion, creativeId) }

  subscribe() {
    if (!this.creativeId) return
    this.unsubscribe()
    this.hasPresenceConnected = false
    this.presenceSubscription = createSubscription(
      { channel: 'CommentsPresenceChannel', creative_id: this.creativeId },
      {
        connected: () => {
          if (this.hasPresenceConnected) {
            this.listController?.loadInitialComments()
          }
          this.hasPresenceConnected = true
          this.reportViewingTopic()
          this.startPresenceHeartbeat()
        },
        received: (data) => this.handlePresenceMessage(data),
      },
    )
  }

  unsubscribe() {
    this.stopPresenceHeartbeat()
    if (this.presenceSubscription) {
      this.presenceSubscription.unsubscribe()
      this.presenceSubscription = null
    }
    this.stoppedTyping()
  }

  reportViewingTopic() {
    if (!this.presenceSubscription) return

    this.presenceSubscription.perform('viewing_topic', viewingTopicPayload(this))
  }

  startPresenceHeartbeat() {
    this.stopPresenceHeartbeat()
    this.presenceHeartbeatHandle = setInterval(() => {
      this.presenceSubscription?.perform('heartbeat')
    }, PRESENCE_HEARTBEAT_INTERVAL)
  }

  stopPresenceHeartbeat() {
    if (this.presenceHeartbeatHandle) {
      clearInterval(this.presenceHeartbeatHandle)
      this.presenceHeartbeatHandle = null
    }
  }

  refreshTypingUser(id, name) {
    clearTimeout(this.typingTimers[id])
    this.typingTimers[id] = setTimeout(() => this.removeTypingUser(id), TYPING_TIMEOUT)

    // Repeated pings extend the timeout without restarting the avatar ripple.
    const newItem = !(id in this.typingUsers)
    if (!newItem && this.typingUsers[id] === name) return

    this.typingUsers[id] = name
    // Force scrolling only on the local user's first typing frame.
    this.renderTypingIndicator({ newItem, force: newItem && String(id) === String(this.currentUserId) })
  }

  removeTypingUser(id) {
    clearTimeout(this.typingTimers[id])
    delete this.typingTimers[id]
    delete this.typingUsers[id]
    this.renderTypingIndicator()
  }

  handlePresenceMessage(data) {
    if (data.ids) {
      this.currentPresentIds = data.ids.map((id) => parseInt(id, 10))
      this.renderParticipants(this.currentPresentIds, { preserveMenus: true })
      this.updateReadReceiptPresence(this.currentPresentIds)
      this.dispatchPresenceChanged(this.currentPresentIds)
    }
    if (data.typing) {
      const { id, name, topic_id: topicId } = data.typing
      if (!this.isSelectedTopic(topicId)) return

      this.refreshTypingUser(id, name)
    }
    if (data.stop_typing) {
      const { id, topic_id: topicId } = data.stop_typing
      if (!this.isSelectedTopic(topicId)) return

      this.removeTypingUser(id)
    }
    if (data.shares_changed) {
      const shareChange = data.shares_changed
      const affectedCurrentUser = this.currentUserId && String(shareChange.user_id) === String(this.currentUserId)

      if (!affectedCurrentUser) {
        this.loadParticipants()
        return
      }

      if (shareChange.can_comment_changed && typeof shareChange.can_comment === 'boolean') {
        this.formController?.setCommentPermission(shareChange.can_comment)
      }

      if (shareChange.has_access === false) {
        this.handleAccessRevoked()
        return
      }

      this.loadParticipants()
      return
    }
    if (data.channel_chips) {
      this.refreshChannelChips(data.channel_chips.topic_id)
    }
    if (data.agent_status) {
      const { id, name, status, task_id } = data.agent_status
      if (!this.agentStatusInScope(data.agent_status)) return
      const sameStream = this.isRepeatedStream(data.agent_status)
      const isNewAgent = (status === 'thinking' || status === 'streaming') && !(id in this.typingUsers)
      if (LIVE_AGENT_STATUSES.has(status)) {
        this.typingUsers[id] = name
        this.agentStates[id] = status
        if (!this.activeAgentTasks[id]) this.activeAgentTasks[id] = []
        if (task_id && !this.activeAgentTasks[id].includes(task_id)) {
          this.activeAgentTasks[id].push(task_id)
        }
        // Streaming heartbeat: transition to thinking if no update within timeout
        this.clearStreamingHeartbeat(id)
        if (status === 'streaming') {
          this.streamingHeartbeatTimers[id] = setTimeout(() => {
            this.agentStates[id] = 'thinking'
            delete this.streamingHeartbeatTimers[id]
            this.renderTypingIndicator()
          }, STREAMING_HEARTBEAT_TIMEOUT)
        }
        this.startAgentTaskPoll()
      } else {
        this.dropAgentTask(id, task_id)
        this.maybeStopAgentTaskPoll()
      }
      this.syncGlobalAgentTasks()
      if (!sameStream) this.renderTypingIndicator({ newItem: isNewAgent })
    }
  }

  // Only show the typing indicator for an agent working on this creative + topic.
  agentStatusInScope({ id, status, task_id, topic_id: topicId, creative_id: agentCreativeId }) {
    if (agentCreativeId && String(agentCreativeId) !== String(this.creativeId)) return false
    if (topicId) return this.isSelectedTopic(topicId)
    // Turns are tracked per agent as an array, so a legacy idle has to match a
    // member — String() on the array only happens to work at length 1.
    const activeTaskIds = this.activeAgentTasks?.[id] || []
    return Boolean(status === 'idle' && task_id &&
      activeTaskIds.some((activeTaskId) => String(activeTaskId) === String(task_id)))
  }

  // Repeated stream heartbeats must re-arm the timeout without restarting the ripple.
  isRepeatedStream({ id, name, status, task_id }) {
    return status === 'streaming' && this.agentStates[id] === status &&
      this.typingUsers[id] === name && (!task_id || this.activeAgentTasks[id]?.includes(task_id))
  }

  handleAccessRevoked() {
    const creativeId = this.creativeId
    this.formController?.setCommentPermission(false)
    this.resetParticipantState()
    this.renderTypingIndicator()
    document.dispatchEvent(new CustomEvent('workspace-tree:invalidate', {
      detail: { creativeIds: [String(creativeId)] },
    }))
    alertDialog(this.element.dataset.noPermissionText || 'No permission')
    if (this.popupController?.isDocked()) {
      this.popupController.resetDockedToEmpty()
    } else {
      this.popupController?.close()
    }
  }

  renderParticipants(...args) { return participants.renderParticipants(this, ...args) }
  updateRenderedParticipantPresence(presentIds) { return participants.updateRenderedParticipantPresence(this, presentIds) }

  get participantUserMenuLabels() {
    return userMenuLabels(this.element)
  }

  updateParticipantActionButtons(...args) { return participants.updateParticipantActionButtons(this, ...args) }

  // --- Participant list popup (mirrors the topic list button) ---
  get participantListToggleGuard() {
    this._participantListToggleGuard ||= new PopupToggleGuard()
    return this._participantListToggleGuard
  }

  prepareParticipantListToggle(event) { return participants.prepareParticipantListToggle(this, event) }
  finishParticipantListToggle(event) { return participants.finishParticipantListToggle(this, event) }
  cancelParticipantListToggle(...args) { return participants.cancelParticipantListToggle(this, ...args) }
  _participantListPopup() { return participants._participantListPopup(this) }
  _closeParticipantListPopup() { return participants._closeParticipantListPopup(this) }
  openParticipantListPopup(event) { return participants.openParticipantListPopup(this, event) }
  participantListItems(...args) { return participants.participantListItems(this, ...args) }
  selectParticipantListItem(item) { return participants.selectParticipantListItem(this, item) }
  refreshOpenParticipantListPopup(...args) { return participants.refreshOpenParticipantListPopup(this, ...args) }
  handleParticipantListClose(event) { return participants.handleParticipantListClose(this, event) }
  setParticipantListButtonExpanded(expanded) { return participants.setParticipantListButtonExpanded(this, expanded) }
  renderTypingIndicator(...args) { return participants.renderTypingIndicator(this, ...args) }
  typingEntry(id) { return participants.typingEntry(this, id) }

  // Distance (px) from the right edge still counted as "at the end". A small
  // slack absorbs sub-pixel rounding and momentum scroll so stick-to-end stays
  // engaged when the user is effectively, but not exactly, at the edge.
  static STICK_TO_END_THRESHOLD = 24

  get scrollRowElement() {
    return this.hasScrollRowTarget ? this.scrollRowTarget : null
  }

  // True when the horizontal scroll row is at (or near) its right edge — i.e.
  // the user is looking at the newest items rather than scrolled back. Returns
  // true when there is no scroll row or no overflow (nothing to yank away from).
  isScrollRowAtEnd() {
    const el = this.scrollRowElement
    if (!el) return true
    const threshold = this.constructor.STICK_TO_END_THRESHOLD
    return el.scrollLeft + el.clientWidth >= el.scrollWidth - threshold
  }

  scrollRowToEnd() {
    const el = this.scrollRowElement
    if (!el) return
    el.scrollLeft = el.scrollWidth
  }

  // Stop buttons are rendered by the server for each task.
  syncGlobalAgentTasks() {}
  cancelAllAgentTasks() { return tasks.cancelAllAgentTasks(this) }
  cancelAgentTask(taskId, agentId) { return tasks.cancelAgentTask(this, taskId, agentId) }
  clearChannelChips() { return tasks.clearChannelChips(this) }
  refreshChannelChips(topicId) { return tasks.refreshChannelChips(this, topicId) }
  detachChannel(event) { return tasks.detachChannel(this, event) }

  clearTypingTimers() {
    Object.values(this.typingTimers).forEach((timer) => clearTimeout(timer))
    this.typingTimers = {}
  }

  // Every indicator on screen belongs to the topic being left, and the replay that
  // follows is scoped to the new one — so the whole agent state goes, heartbeats and
  // poll included. A surviving poll would keep resurrecting the old topic's turns.
  clearTopicIndicators() {
    this.resetAgentActivity()
    this.renderTypingIndicator()
  }

  get typingTopicId() {
    return this.selectedTopicId || this.mainTopicId
  }

  isSelectedTopic(topicId) {
    return Boolean(
      this.selectedTopicId &&
      topicId &&
      String(topicId) === String(this.selectedTopicId)
    )
  }

  // ── Streaming heartbeat ─────────────────────────────────

  clearStreamingHeartbeat(agentId) {
    if (this.streamingHeartbeatTimers[agentId]) {
      clearTimeout(this.streamingHeartbeatTimers[agentId])
      delete this.streamingHeartbeatTimers[agentId]
    }
  }

  clearAllStreamingHeartbeats() {
    Object.values(this.streamingHeartbeatTimers).forEach((timer) => clearTimeout(timer))
    this.streamingHeartbeatTimers = {}
  }

  startAgentTaskPoll() { return tasks.startAgentTaskPoll(this) }
  stopAgentTaskPoll() { return tasks.stopAgentTaskPoll(this) }
  maybeStopAgentTaskPoll() { return tasks.maybeStopAgentTaskPoll(this) }
  pollAgentTaskStatuses() { return tasks.pollAgentTaskStatuses(this) }

  handleInput() {
    this.typing()
  }

  handleFocus() {
    if (!this.isMobile()) return
    this.adjustForKeyboard()
    if (window.visualViewport) {
      this.visualViewportHandler = () => this.adjustForKeyboard()
      window.visualViewport.addEventListener('resize', this.visualViewportHandler)
      window.visualViewport.addEventListener('scroll', this.visualViewportHandler)
    }
  }

  handleBlur() {
    this.stoppedTyping()
    this.element.style.removeProperty('--chat-visible-height')
    this.element.style.removeProperty('--chat-visible-top')
    this.element.style.bottom = ''
    this.element.style.maxHeight = ''
    this.releaseVisualViewport()
  }

  releaseVisualViewport() {
    window.visualViewport?.removeEventListener('resize', this.visualViewportHandler)
    window.visualViewport?.removeEventListener('scroll', this.visualViewportHandler)
    this.visualViewportHandler = null
  }

  resetTypingTimeout() {
    if (this.typingTimeoutHandle) clearTimeout(this.typingTimeoutHandle)
    this.typingTimeoutHandle = setTimeout(() => this.stoppedTyping(), TYPING_TIMEOUT)
  }

  adjustForKeyboard() {
    if (!this.isMobile()) return
    let inset = 0
    if (window.visualViewport) {
      const vv = window.visualViewport
      this.element.style.setProperty('--chat-visible-height', `${vv.height}px`)
      this.element.style.setProperty('--chat-visible-top', `${vv.offsetTop}px`)
      inset = window.innerHeight - (vv.height + vv.offsetTop)
      if (inset < 0) inset = 0
    }
    this.element.style.bottom = `${inset}px`
    this.element.style.maxHeight = inset > 0
      ? `${window.innerHeight - inset}px`
      : ''
  }

  isMobile() {
    return window.innerWidth <= 600 || (window.innerWidth <= 960 && window.innerHeight <= 500)
  }

  updateReadReceiptPresence(presentIds = []) {
    const avatars = this.element.querySelectorAll('.read-receipt-avatars .comment-presence-avatar')
    const presentLookup = new Set(presentIds)

    avatars.forEach((avatar) => {
      const userId = parseInt(avatar.dataset.userId, 10)
      if (Number.isNaN(userId)) return
      if (presentLookup.has(userId)) {
        avatar.classList.remove('inactive')
      } else {
        avatar.classList.add('inactive')
      }
    })
  }

  dispatchPresenceChanged(presentIds = []) {
    this.element.dispatchEvent(new CustomEvent('comments--presence:changed', {
      detail: { presentIds },
    }))
  }

}
