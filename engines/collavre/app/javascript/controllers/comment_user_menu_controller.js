import { Controller } from '@hotwired/stimulus'

export default class extends Controller {
  static targets = ['status', 'statusLabel', 'primaryAgent', 'contact']
  static values = {
    userId: Number,
    userName: String,
  }

  connect() {
    this.popupElement = this.element.closest('[data-controller~="comments--presence"]')
    this.handlePresenceChanged = this.handlePresenceChanged.bind(this)
    this.popupElement?.addEventListener('comments--presence:changed', this.handlePresenceChanged)
    this.syncPresence()
  }

  disconnect() {
    this.popupElement?.removeEventListener('comments--presence:changed', this.handlePresenceChanged)
  }

  visitProfile(event) {
    // Keep the link in the document until its native navigation runs. The
    // parent popup's delegated click handler otherwise hides it during the
    // same event, which can cancel the link activation in some browsers.
    event.stopPropagation()
  }

  mention(event) {
    // This action owns both the command and its close behavior. If the chat
    // composer is unavailable, leave the menu open instead of making a failed
    // mention look successful.
    event?.stopPropagation()
    const mentionMenu = this.application.getControllerForElementAndIdentifier(
      this.popupElement,
      'comments--mention-menu'
    )
    if (!mentionMenu) return

    mentionMenu.insertMention({ id: this.userIdValue, name: this.userNameValue })
    mentionMenu.textareaTarget?.focus()
    this.popupMenuController?.hide()
  }

  get topicsController() {
    return this.application.getControllerForElementAndIdentifier(this.popupElement, 'comments--topics')
  }

  get assignableTopic() {
    const topics = this.topicsController
    if (!topics?.canSetPrimaryAgent || !topics.currentTopicId) return null
    const topic = (topics.topics || []).find(t => String(t.id) === String(topics.currentTopicId))
    if (!topic || topic.agent_locked || topic.archived || topic.read_only) return null
    return topic
  }

  isPrimaryAgent(topic) {
    return String(topic?.primary_agent?.id) === String(this.userIdValue)
  }

  syncPrimaryAgent() {
    if (!this.hasPrimaryAgentTarget) return
    const topic = this.assignableTopic
    const button = this.primaryAgentTarget
    button.disabled = this.assigning || !topic
    button.textContent = this.isPrimaryAgent(topic) ? button.dataset.clearText : button.dataset.setText
  }

  async setPrimaryAgent(event) {
    event.stopPropagation()
    const topic = this.assignableTopic
    if (!this.hasPrimaryAgentTarget || !topic || this.assigning) return

    this.assigning = true
    this.syncPrimaryAgent()
    try {
      await this.topicsController.setTopicPrimaryAgent(topic.id, this.isPrimaryAgent(topic) ? null : { id: this.userIdValue })
    } finally {
      this.assigning = false
      this.syncPrimaryAgent()
    }
  }

  handlePresenceChanged(event) {
    this.updatePresence(event.detail?.presentIds || [])
  }

  syncPresence() {
    this.updatePresence(this.presenceController?.currentPresentIds || [])
  }

  get isAgent() {
    return this.element.matches('[data-controller~="comment-agent-model"]')
  }

  refreshAgentPresence() {
    if (!this.isAgent) return

    this.presenceController?.loadParticipants(undefined, { preserveMenus: true })
  }

  get presenceController() {
    return this.application.getControllerForElementAndIdentifier(this.popupElement, 'comments--presence')
  }

  get popupMenuController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'popup-menu')
  }

  updatePresence(presentIds) {
    if (!this.hasStatusTarget || !this.hasStatusLabelTarget) return

    // Asked of the presence controller rather than answered here, so a
    // gateway-backed agent reads the same on its message avatar as it does on
    // the participant strip. Without a presence controller (this menu rendered
    // outside the chat popup) chat presence is all there is.
    const state = this.presenceController
      ? this.presenceController.userHealthState(this.userIdValue, presentIds)
      : this.fallbackHealthState(presentIds)
    this.statusTarget.classList.remove('is-online', 'is-offline', 'is-unknown', 'is-check_error')
    this.statusTarget.classList.add(`is-${state.kind}`)
    this.statusLabelTarget.textContent = state.label
    if (this.isAgent) this.syncContact(state.online)
  }

  syncContact(online) {
    if (!this.hasContactTarget || !this.popupElement) return
    const participant = this.presenceController?.participantsData?.find(user => String(user.id) === String(this.userIdValue))
    const taskId = participant?.agent_quota?.task_id
    const mode = online ? 'mention' : Number.isSafeInteger(taskId) ? String(taskId) : 'refresh'
    if (this.contactTarget.dataset.mode === mode) return

    // Replacing the action also disconnects the previous task's cooldown timer.
    const labels = this.popupElement.dataset
    const button = document.createElement('button')
    button.type = 'button'
    button.className = 'popup-menu-item'
    button.setAttribute('role', 'menuitem')
    button.dataset.commentUserMenuTarget = 'contact'
    button.dataset.mode = mode
    button.textContent = online ? labels.userMenuMentionText : labels.checkStatus
    if (mode === 'mention') {
      button.dataset.action = 'click->comment-user-menu#mention'
    } else if (mode === 'refresh') {
      button.dataset.action = 'click->comment-user-menu#checkStatus'
    } else {
      Object.assign(button.dataset, {
        controller: 'quota-recheck', action: 'click->quota-recheck#check', taskId,
        checking: labels.quotaChecking, failed: labels.quotaFailed, cooldown: labels.quotaCooldown
      })
    }
    this.contactTarget.replaceWith(button)
  }

  async checkStatus(event) {
    event.stopPropagation()
    const button = event.currentTarget
    button.disabled = true
    button.textContent = this.popupElement.dataset.quotaChecking
    try {
      await this.presenceController.loadParticipants(undefined, { preserveMenus: true })
    } finally {
      button.disabled = false
      button.textContent = this.popupElement.dataset.checkStatus
    }
  }

  fallbackHealthState(presentIds) {
    const online = presentIds.some((id) => String(id) === String(this.userIdValue))
    return {
      online,
      kind: online ? 'online' : 'offline',
      label: online ? this.statusTarget.dataset.onlineText : this.statusTarget.dataset.offlineText,
    }
  }
}
