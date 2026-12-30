import { routeMessage, finishConversation } from './inbox_route'
import { Controller } from '@hotwired/stimulus'
import chatHistory from '../../lib/chat_history'
import csrfFetch from '../../lib/api/csrf_fetch'
import { setCreativeTitle } from '../../lib/creative_title'
import { collavreMountPath } from '../../lib/utils/creative_link_url'
import { invalidateCreativeTree } from '../../lib/creative_tree_invalidation'

const headers = { 'Content-Type': 'application/json', Accept: 'application/json' }

const creativePath = id => collavreMountPath() + '/creatives/' + id

// Send only a few keywords in the filtered request body, never the full draft in a URL.
export function draftKeywords(text) {
  if (text.trimStart().startsWith('/')) return []
  const words = text.slice(0, 300).replace(/@\S+/gu, '').match(/[\p{L}\p{N}]{2,40}/gu) || []
  return [...new Set(words.map(word => word.replace(/^([가-힣]{2,})(?:은|는|이|가|을|를|에서|으로)$/u, '$1')))].slice(0, 5)
}

export default class extends Controller {
  static targets = ['finish', 'suggestions', 'results', 'panel', 'picker', 'destination', 'details', 'before', 'audience', 'text', 'error', 'apply', 'length']
  static values = { suggestions: String, labels: Object }

  get form() { return this.application.getControllerForElementAndIdentifier(this.element, 'comments--form') }
  get topics() { return this.application.getControllerForElementAndIdentifier(this.element, 'comments--topics') }

  route(text, restricted) { return routeMessage(this, draftKeywords(text), text, restricted) }

  finishConversation() { return finishConversation(this) }

  disconnect() {
    this.clear()
    this.cancel()
  }

  updateFinish(detail) {
    if (this.hasFinishTarget) {
      this.finishTarget.hidden = !this.ownInbox || !detail.topicId || detail.readOnly ||
        [detail.mainTopicId, detail.systemTopicId].some(id => String(id) === String(detail.topicId)) ||
        !this.canOrganize(detail.topicId)
    }
  }

  // The server organizes only active, top-level topics that no agent session owns.
  canOrganize(id) {
    const topic = this.topics?.topics?.find(item => String(item.id) === String(id))
    return Boolean(topic) && !topic.parent_topic_id && !topic.agent_locked
  }

  topicChanged({ detail }) {
    this.clear()
    this.updateFinish(detail)
    if (detail.userInitiated || !this.ownInbox) this.cancel()
    this.element.toggleAttribute('data-own-inbox', this.ownInbox)
    // A deleted Main is recreated with a new id. Until it arrives, stay in All items.
    if (!this.ownInbox || !detail.mainTopicId) return
    this.element.dataset.inboxMainId = detail.mainTopicId
    if (!this.element.hasAttribute('data-all-items') || !detail.isInbox) return
    if (String(detail.topicId) === this.element.dataset.inboxMainId) return

    this.element.removeAttribute('data-all-items')
    const label = document.querySelector('.inbox-menu-btn')?.dataset.creativeSnippet
    const snippet = setCreativeTitle(this.element.querySelector('#comments-popup-title'), label || '', this.element.dataset.creativeId)
    this.element.dataset.creativeSnippet = snippet
    chatHistory.push({ creativeId: this.element.dataset.creativeId, snippet, canComment: true })
    this.application.getControllerForElementAndIdentifier(this.element, 'comments--popup')?.syncDockedUI()
  }

  get ownInbox() {
    return this.hasSuggestionsTarget && this.element.dataset.creativeId === this.element.getAttribute('data-comments--attention-inbox-id-value')
  }

  get canSuggest() {
    if (!this.ownInbox || this.element.classList.contains('attention-active')) return false
    const form = this.form
    return form.canComment && !form.sending && !form.editingId && !form.privateCheckboxTarget.checked &&
      !form._reviewStore.holdsReview && !form.quotedCommentIdTarget.value && !form.currentImageFiles().length &&
      String(form.currentTopicId) === this.element.dataset.inboxMainId
  }

  clear() {
    this.routeDialog?.close()
    this.routeDialog = null
    this.dismissed = false
    this.hide()
  }

  hide() {
    clearTimeout(this.timer)
    this.lookup?.abort()
    if (this.hasSuggestionsTarget) this.suggestionsTarget.hidden = true
  }

  dismiss() {
    this.dismissed = true
    this.hide()
  }

  suggest(event) {
    this.hide()
    const text = event.target.value
    if (!text.trim()) this.dismissed = false
    if (this.dismissed || event.isComposing || !this.canSuggest) return
    const tokens = draftKeywords(text)
    if (tokens.length) this.timer = setTimeout(() => this.lookupSuggestions(tokens, text), 500)
  }

  async lookupSuggestions(tokens, text) {
    this.lookup = new AbortController()
    const { signal } = this.lookup
    try {
      const response = await csrfFetch(this.suggestionsValue, {
        method: 'POST', headers, signal, body: JSON.stringify({ search_tokens: tokens })
      })
      if (!response.ok) return
      const rows = await response.json()
      if (signal.aborted || !this.canSuggest || this.form.textareaTarget.value !== text) return
      this.resultsTarget.replaceChildren(...rows.map(row => this.result(row)))
      this.suggestionsTarget.hidden = !rows.length
    } catch {
      // An offline or aborted suggestion must never interfere with composing.
    }
  }

  result(row) {
    const line = document.createElement('div')
    const info = document.createElement('div')
    const title = document.createElement('strong')
    title.textContent = row.topic_id ? '# ' + row.title : row.title
    const summary = document.createElement('small')
    summary.textContent = [row.date, row.excerpt].filter(Boolean).join(' · ')
    info.append(title, summary)
    const action = document.createElement(row.topic_id ? 'button' : 'a')
    if (row.topic_id) {
      action.type = 'button'
      action.textContent = this.labelsValue.continue
      action.addEventListener('click', () => this.resume(row.topic_id))
    } else {
      action.href = creativePath(row.creative_id)
      action.target = '_blank'
      action.rel = 'noopener'
      action.textContent = this.labelsValue.preview
    }
    line.append(info, action)
    return line
  }

  resume(id) {
    const topic = this.topics.topics.find(item => String(item.id) === String(id))
    this.clear()
    if (!topic || topic.read_only || !this.canSuggest) return
    // Inbox topics already share one draft key. Switching the active topic
    // keeps the unsent text in the composer without copying any messages.
    this.topics.selectTopic(String(id), { userInitiated: true })
    this.form.focusTextarea({ explicit: true })
  }

  review({ currentTarget }) {
    const item = currentTarget.closest('.comment-item')
    if (!this.ownInbox || item.dataset.creativeId !== this.element.dataset.creativeId || this.saving) return
    if (currentTarget === this.sourceButton && !this.panelTarget.hidden) {
      this.panelTarget.querySelector('details').open = true
      this.textTarget.focus()
      return
    }
    this.sourceButton = currentTarget
    this.destinationTarget.value = ''
    this.textTarget.value = item.querySelector('[data-comment-target="content"]').innerText.trim()
    this.resetPreview()
    this.hide()
    this.panelTarget.hidden = false
    this.panelTarget.querySelector('details').open = true
    this.attachReview(item, this.panelTarget)
  }

  attachReview(item, panel) {
    item.append(panel)
    // Moving the card reconnects the nested picker on the next Stimulus turn.
    queueMicrotask(() => {
      if (panel.hidden || !this.hasDestinationTarget || this.destinationId) return
      if (document.activeElement === this.sourceButton || document.activeElement === document.body) this.destinationTarget.focus()
    })
  }

  abortPreview() {
    this.read?.abort()
  }

  // A topic refresh can replace the whole message while the card is inline.
  panelTargetDisconnected(panel) {
    if (this.element.contains(panel) || !this.hasSuggestionsTarget) return
    const source = panel.closest('.comment-item')
    const replacement = source?.id ? document.getElementById(source.id) : null
    const button = replacement?.querySelector('.inbox-review')
    if (button && this.ownInbox && this.element.contains(button) && replacement.dataset.topicId === source.dataset.topicId) {
      this.sourceButton = button
      return this.attachReview(replacement, panel)
    }
    this.closePanel(panel)
  }

  cancel() {
    if (!this.saving && this.hasPanelTarget && !this.panelTarget.hidden) this.closePanel()
  }

  closePanel(panel = this.panelTarget) {
    this.abortPreview()
    panel.hidden = true
    this.suggestionsTarget.after(panel)
  }

  resetPreview() {
    this.abortPreview()
    this.destinationId = null
    this.version = null
    this.detailsTarget.hidden = true
    this.errorTarget.textContent = ''
    this.validate()
  }

  chooseDestination() {
    if (this.destinationId) return this.destinationTarget.select()
    const picker = this.application.getControllerForElementAndIdentifier(this.pickerTarget, 'inline-creative-picker')
    if (!picker?.listTarget.hidden) return
    picker.open(null, item => this.preview(item), null, {
      lookup: async query => {
        const rows = await this.fetchPreview('?search=' + encodeURIComponent(query))
        return rows?.map(row => ({ id: row.id, description: row.title + ' · #' + row.id }))
      }
    })
  }

  destinationChanged() {
    this.resetPreview()
    this.chooseDestination()
  }

  async fetchPreview(path) {
    this.abortPreview()
    this.read = new AbortController()
    const { signal } = this.read
    try {
      const response = await csrfFetch(this.panelTarget.dataset.url + path, { signal, headers })
      if (!response.ok) throw new Error()
      const result = await response.json()
      if (!signal.aborted) return result
    } catch {
      if (!signal.aborted) this.errorTarget.textContent = this.labelsValue.failed
    }
  }

  async preview({ id, label }) {
    this.resetPreview()
    this.destinationTarget.value = label
    this.destinationId = id
    const data = await this.fetchPreview('/' + id)
    if (!data) return
    this.beforeTarget.textContent = data.before
    this.audienceTarget.textContent = data.audience
    this.version = data.version
    this.detailsTarget.hidden = false
    this.validate()
  }

  validate() {
    const text = this.textTarget.value
    const tooLong = text.length > this.textTarget.maxLength
    this.lengthTarget.hidden = !tooLong
    this.applyTarget.disabled = !this.version || this.saving || !text.trim() || tooLong
  }

  async apply() {
    if (this.applyTarget.disabled || !this.ownInbox) return
    const id = this.destinationId
    this.setSaving(true)
    try {
      const response = await csrfFetch(this.panelTarget.dataset.url + '/' + id, {
        method: 'PATCH', headers, body: JSON.stringify({ conclusion: this.textTarget.value, version: this.version })
      })
      if (response.status === 409) {
        this.resetPreview()
        this.destinationTarget.value = ''
        this.errorTarget.textContent = this.labelsValue.conflict
        return
      }
      if (!response.ok) throw new Error()
      this.closePanel()
      this.applied(id)
    } catch {
      this.errorTarget.textContent = this.labelsValue.failed
    } finally {
      this.setSaving(false)
    }
  }

  setSaving(saving) {
    this.saving = saving
    this.panelTarget.querySelectorAll('input, textarea, button').forEach(el => { el.disabled = saving })
    this.validate()
  }

  applied(id) {
    const link = document.createElement('a')
    link.href = creativePath(id)
    link.textContent = this.labelsValue.applied + ' · ' + this.destinationTarget.value
    this.sourceButton.closest('.comment-item').append(link)
    this.sourceButton.remove()
    invalidateCreativeTree()
  }
}
