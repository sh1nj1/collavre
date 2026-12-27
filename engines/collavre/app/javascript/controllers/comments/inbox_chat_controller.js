import { Controller } from '@hotwired/stimulus'
import chatHistory from '../../lib/chat_history'
import csrfFetch from '../../lib/api/csrf_fetch'
import { setCreativeTitle } from '../../lib/creative_title'
import { collavreMountPath } from '../../lib/utils/creative_link_url'
import { refreshRow } from '../../modules/creative_row_editor/tree_refresh'

const headers = { 'Content-Type': 'application/json', Accept: 'application/json' }

const creativePath = id => collavreMountPath() + '/creatives/' + id

// Send only a few keywords in the filtered request body, never the full draft in a URL.
export function draftKeywords(text) {
  if (text.trimStart().startsWith('/')) return []
  const words = text.slice(0, 300).replace(/@\S+/gu, '').match(/[\p{L}\p{N}]{2,40}/gu) || []
  return [...new Set(words.map(word => word.replace(/^([가-힣]{2,})(?:은|는|이|가|을|를|에서|으로)$/u, '$1')))].slice(0, 5)
}

export default class extends Controller {
  static targets = ['suggestions', 'results', 'panel', 'query', 'destination', 'details', 'before', 'audience', 'text', 'error', 'apply', 'length']
  static values = { suggestions: String, labels: Object }

  get form() { return this.application.getControllerForElementAndIdentifier(this.element, 'comments--form') }
  get topics() { return this.application.getControllerForElementAndIdentifier(this.element, 'comments--topics') }

  disconnect() {
    this.clear()
    this.cancel()
  }

  topicChanged({ detail }) {
    this.clear()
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
    this.queryTarget.value = ''
    this.textTarget.value = item.querySelector('[data-comment-target="content"]').innerText.trim()
    this.hide()
    item.append(this.panelTarget)
    this.panelTarget.hidden = false
    this.panelTarget.querySelector('details').open = true
    this.queryTarget.focus()
    this.search()
  }

  abortPreview() {
    clearTimeout(this.searchTimer)
    this.read?.abort()
  }

  // A topic refresh can replace the whole message while the card is inline.
  panelTargetDisconnected(panel) {
    if (this.element.contains(panel) || !this.hasSuggestionsTarget) return
    this.abortPreview()
    panel.hidden = true
    this.suggestionsTarget.after(panel)
  }

  cancel() {
    if (!this.saving && this.hasPanelTarget && !this.panelTarget.hidden) this.closePanel()
  }

  closePanel() {
    this.abortPreview()
    this.panelTarget.hidden = true
    this.suggestionsTarget.after(this.panelTarget)
  }

  resetPreview() {
    this.abortPreview()
    this.version = null
    this.detailsTarget.hidden = true
    this.errorTarget.textContent = ''
    this.validate()
  }

  search() {
    this.resetPreview()
    this.destinationTarget.replaceChildren(new Option(this.labelsValue.choose, ''))
    const query = this.queryTarget.value.trim()
    this.searchTimer = setTimeout(async () => {
      const rows = await this.fetchPreview('?search=' + encodeURIComponent(query))
      if (!rows) return
      if (!rows.length) this.destinationTarget.replaceChildren(new Option(this.labelsValue.none, ''))
      for (const row of rows) this.destinationTarget.add(new Option(row.title + ' · #' + row.id, row.id))
    }, query ? 300 : 0)
  }

  async fetchPreview(path) {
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

  async preview() {
    this.resetPreview()
    const id = this.destinationTarget.value
    if (!id) return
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
    const id = this.destinationTarget.value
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
    this.panelTarget.querySelectorAll('input, select, textarea, button').forEach(el => { el.disabled = saving })
    this.validate()
  }

  applied(id) {
    const link = document.createElement('a')
    link.href = creativePath(id)
    link.textContent = this.labelsValue.applied + ' · ' + this.destinationTarget.selectedOptions[0].textContent
    this.sourceButton.closest('.comment-item').append(link)
    this.sourceButton.remove()
    document.dispatchEvent(new CustomEvent('workspace-tree:invalidate'))
    refreshRow(document.querySelector('.creative-tree[data-id="' + id + '"]'))
  }
}
