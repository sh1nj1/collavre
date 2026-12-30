import { setRoute, openRoute } from './inbox_route'
import { applyFormTopic } from './chat_topic_session'
import { connectComposerInput, disconnectComposerInput } from './composer_input'
import { exitResend } from './resend_prefill'
import { registerMessageLinkDrop } from './message_link_drop'
import { Controller } from '@hotwired/stimulus'
import { renderMarkdownInContainer } from '../../lib/utils/markdown'
import { appendCommentDestination, buildCommentRequest, showSubmissionError, parseCommentRequestResponse } from './comment_form_request'
import ReviewQuotesStore from './review_quotes_store'
import FormDraftManager from './form_draft_manager'
import { appendRunOptions } from './run_options_controller'
import chatDrafts from '../../lib/chat_drafts'
import { applyQuoteTarget, creativeQuoteSource, scrollToQuoteSource } from '../../lib/creative_quote'
import { placeComment } from './sub_topic_source'
import { prepareSubmission, applySubmission } from './composer_submission'
import { markInboxReplyTarget, pinInboxReplyTarget, updateInboxReplyMode } from './inbox_reply_target'
import * as voice from './composer_voice'
import * as attachments from './composer_attachments'
import * as quotes from './composer_quotes'
import * as editing from './composer_editing'

// In-flight comment sends, keyed by creative id. This lives at module scope —
// not on the controller instance — so the duplicate-submit guard survives a
// Stimulus reconnect (Turbo morph / re-render) mid-send. The instance-only
// `this.sending` flag is reset by connect() and cannot be relied on alone:
// a reconnect while a slow request is in flight would re-enable sending and let
// an impatient second Enter submit the same comment twice.
const inFlightSends = new Set()
const sendKeyFor = (creativeId) => `creative:${creativeId}`

export default class extends Controller {
  static targets = [
    'form',
    'textarea',
    'submit',
    'privateCheckbox',
    'cancel',
    'searchButton',
    'voiceButton',
    'imageInput',
    'imageButton',
    'attachmentList',
    'quotedCommentId',
    'quotedText',
    'quoteIndicator',
    'quoteIndicatorText',
    'reviewQuotesContainer',
    'quoteCancelButton',
  ]

  get _drafts() {
    this.__drafts ||= new FormDraftManager(this)
    return this.__drafts
  }

  connect() {
    this.dnd = registerMessageLinkDrop(this)
    this.creativeId = null
    this.editingId ??= null
    this.sending = false
    this._reviewStore ||= new ReviewQuotesStore()
    this.cachedImageFiles = null

    this.handleSubmit = this.handleSubmit.bind(this)
    this.handleSend = this.handleSend.bind(this)
    this.handleCancel = this.handleCancel.bind(this)
    this.handleSearch = this.handleSearch.bind(this)
    this.handleVoiceToggle = this.handleVoiceToggle.bind(this)
    this.handleRecognitionStart = this.handleRecognitionStart.bind(this)
    this.handleRecognitionEnd = this.handleRecognitionEnd.bind(this)
    this.handleRecognitionResult = this.handleRecognitionResult.bind(this)
    this.handleRecognitionError = this.handleRecognitionError.bind(this)
    this.handleImageButtonClick = this.handleImageButtonClick.bind(this)
    this.handleImageChange = this.handleImageChange.bind(this)
    this.handleDragOver = this.handleDragOver.bind(this)
    this.handleDrop = this.handleDrop.bind(this)

    this.formTarget.addEventListener('submit', this.handleSubmit)
    this.submitTarget.addEventListener('click', this.handleSend)
    this.cancelTarget?.addEventListener('click', this.handleCancel)
    this.searchButtonTarget?.addEventListener('click', this.handleSearch)
    this.voiceButtonTarget?.addEventListener('click', this.handleVoiceToggle)

    this.imageButtonTarget?.addEventListener('click', this.handleImageButtonClick)
    this.imageInputTarget?.addEventListener('change', this.handleImageChange)
    this.formTarget.addEventListener('dragover', this.handleDragOver)
    this.formTarget.addEventListener('drop', this.handleDrop)
    this.handlePaste = this.handlePaste.bind(this)
    this.textareaTarget.addEventListener('paste', this.handlePaste)

    this.recognition = null
    this.listening = false
    this.recognitionActive = false

    connectComposerInput(this)
    this.updateAttachmentList()

    this.handleTopicChange = this.handleTopicChange.bind(this)
    this.element.addEventListener('comments--topics:change', this.handleTopicChange)

    this.handleListLoaded = () => this._updateInboxReplyMode({ listReloaded: true })
    this.element.addEventListener('comments--list:loaded', this.handleListLoaded)

    // A slash command with an input schema takes over the textarea and submits
    // itself (modules/command_menu.js), so a draft the user had already typed
    // cannot go out with it. The menu hands the draft over here instead of
    // discarding it, and we put it back once the send settles.
    this.handleStashDraft = this.handleStashDraft.bind(this)
    this.element.addEventListener('comments--form:stash-draft', this.handleStashDraft)
  }

  handleTopicChange(event) {
    if (event.detail.readOnly || String(this.currentTopicId) !== String(event.detail.topicId)) exitResend(this, true)
    this._drafts.handleTopicChange()
    applyFormTopic(this, event.detail)
    this.updateFormVisibility()
    this._updateInboxReplyMode()
  }

  isMentionMenuVisible() {
    const menu = document.getElementById('mention-menu')
    const commandMenu = document.getElementById('command-menu')
    return menu?.style.display === 'block' || commandMenu?.style.display === 'block'
  }

  disconnect() {
    this.dnd?.destroy()
    disconnectComposerInput(this)
    this._drafts.disconnect()
    this.formTarget.removeEventListener('submit', this.handleSubmit)
    this.submitTarget.removeEventListener('click', this.handleSend)
    this.cancelTarget?.removeEventListener('click', this.handleCancel)
    this.searchButtonTarget?.removeEventListener('click', this.handleSearch)
    this.voiceButtonTarget?.removeEventListener('click', this.handleVoiceToggle)
    this.teardownSpeechRecognition()
    this.imageButtonTarget?.removeEventListener('click', this.handleImageButtonClick)
    this.imageInputTarget?.removeEventListener('change', this.handleImageChange)
    this.formTarget.removeEventListener('dragover', this.handleDragOver)
    this.formTarget.removeEventListener('drop', this.handleDrop)
    this.textareaTarget.removeEventListener('paste', this.handlePaste)
    this.element.removeEventListener('comments--topics:change', this.handleTopicChange)
    this.element.removeEventListener('comments--list:loaded', this.handleListLoaded)
    this.element.removeEventListener('comments--form:stash-draft', this.handleStashDraft)
  }

  get listController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--list')
  }

  get presenceController() {
    return this.application.getControllerForElementAndIdentifier(this.element, 'comments--presence')
  }

  onPopupOpened({ creativeId, canComment, openingControl }) {
    this.creativeId = creativeId
    this.element.dataset.creativeId = creativeId || ''
    if (canComment) this._drafts._draftSaveSuspendedForPermission = false
    // Stale topic ids from the previous creative are cleared by the popup
    // controller BEFORE topics loadTopics() dispatches comments--topics:change,
    // so by the time we get here, currentTopicId already reflects the new
    // creative's restored topic. Do not re-clear it.
    this.canComment = canComment
    this.updateFormVisibility()
    // Capture input entered while topics were loading before reset clears it.
    // Without a pending input timer, a blank textarea must not erase a draft
    // that is waiting in storage to be restored below.
    if (this._drafts._draftSaveTimer) this._flushDraftSave()
    this.resetForm()
    this._drafts._draftSaveSuspendedForPermission = !canComment
    if (canComment && this.shouldAutoFocusOnOpen()) {
      this.focusTextarea({ openingControl })
    }
    this._restoreDraft()
  }

  onChatWillOpen({ creativeId }) {
    this._drafts.onChatWillOpen({ creativeId })
  }

  onPopupClosed() {
    this._flushDraftSave()
    this._drafts._activeDraftKey = null
    this._drafts._activeDraftCreativeId = null
    this._drafts._awaitingEffectiveDraftKeyFor = null
    this._inboxReplyPin = null
    this.stopSpeechRecognition()
    this.resetForm()
  }

  discardDraft() {
    this._drafts.discardDraft()
  }

  setCommentPermission(canComment) { return editing.setCommentPermission(this, canComment) }
  // The list action bar owns selection state. Keep the public hook for callers.
  onSelectionChanged() {}
  shouldAutoFocusOnOpen() { return editing.shouldAutoFocusOnOpen(this) }
  updateFormVisibility() { return editing.updateFormVisibility(this) }
  focusTextarea(options) { return editing.focusTextarea(this, options) }
  startEditing(...args) { return editing.startEditing(this, ...args) }

  handleStashDraft(event) {
    this._drafts.handleStashDraft(event)
  }

  _stashedDraftBelongsToCurrentCreative() {
    return this._drafts._stashedDraftBelongsToCurrentCreative()
  }

  _restoreStashedDraft(submittedText) {
    this._drafts._restoreStashedDraft(submittedText)
  }

  resetForm(options) { return editing.resetForm(this, options) }

  _flushDraftSave() {
    this._drafts._flushDraftSave()
  }

  _restoreDraft() {
    this._drafts._restoreDraft()
  }

  _draftPersistenceDisabled(namespace) {
    return this._drafts._draftPersistenceDisabled(namespace)
  }

  _observeDraft(...args) {
    this._drafts._observeDraft(...args)
  }

  _clearMigratedSubmittedSources(submission) {
    this._drafts._clearMigratedSubmittedSources(submission)
  }

  _persistFailedSubmissionDraft(submission) {
    this._drafts._persistFailedSubmissionDraft(submission)
  }

  setSendingState(isSending) { return editing.setSendingState(this, isSending) }

  handleSubmit(event) {
    event.preventDefault()
    this.handleSend(event)
  }

  handleSpecialSend(store) { return editing.handleSpecialSend(this, store) }

  handleSend(event, route = null) {
    event.preventDefault()
    const commandSubmissionId = event.commandSubmissionId || null
    const store = this._reviewStore
    if (this.handleSpecialSend(store)) return

    const hasText = this.textareaTarget.value.trim().length > 0
    const hasQuotes = !store.isEmpty
    const hasImages = this.currentImageFiles().length > 0
    const sendKey = sendKeyFor(this.creativeId)
    if (this.sending || inFlightSends.has(sendKey) || (!hasText && !hasQuotes && !hasImages) || !this.creativeId) return
    if (!route && !this.editingId && !this._attentionReply && this.element.dataset.inboxMainId &&
        String(this.currentTopicId || this._mainTopicId) === this.element.dataset.inboxMainId) {
      const chat = this.application.getControllerForElementAndIdentifier(this.element, 'comments--inbox-chat')
      if (!chat?.ownInbox || this.routing) return
      this.routing = true
      const text = this.textareaTarget.value
      const topic = this.currentTopicId
      const restricted = this.privateCheckboxTarget.checked || text.trimStart().startsWith('/') || hasQuotes ||
        !!this.quotedCommentIdTarget.value || !hasText
      chat.route(text, restricted).then(choice => {
        if (choice && chat.ownInbox && this.currentTopicId === topic && this.textareaTarget.value === text && !this.editingId) {
          this.handleSend(event, choice)
        } else if (commandSubmissionId) {
          this.element.dispatchEvent(new CustomEvent('comments--form:submit-settled', {
            detail: { submissionId: commandSubmissionId, failed: true }
          }))
        }
      }).finally(() => { this.routing = false })
      return
    }
    inFlightSends.add(sendKey)
    this.sending = true
    this.setSendingState(true)
    this._clearMessageSelection()
    this.presenceController?.stoppedTyping()
    if (commandSubmissionId) {
      this.element.dispatchEvent(new CustomEvent('comments--form:submit-started', {
        detail: { submissionId: commandSubmissionId },
      }))
    }

    const submission = prepareSubmission(this, store, hasQuotes)
    const { submittedDraft, submittedEditingId, submittedText } = submission
    const formData = new FormData(this.formTarget)
    const reply = appendCommentDestination(formData, this, submittedEditingId)
    this._appendPendingReview(formData)

    let settlementUi = Promise.resolve()
    if (route) setRoute(formData, route)
    const send = buildCommentRequest(route?.creative_id || this.creativeId, formData, submittedEditingId)
    const doFetch = () => send().then(response => {
      if (route && response.ok) route.topic_id = response.headers.get('X-Inbox-Topic')
      return response
    })

    doFetch()
      .then((response) => parseCommentRequestResponse(response, doFetch, this))
      .then((html) => {
        applySubmission(this, submission, reply, route ? null : html)
        if (route && !submittedDraft.invalidated && this.currentTopicId == this.element.dataset.inboxMainId) {
          openRoute(this, route)
        }
      })
      .catch((error) => {
        if (submittedDraft.invalidated) return

        // Restore review quotes state on failure so user doesn't lose work
        if (this._reviewStore.hasBackup()) {
          const restoredText = this._reviewStore.restore()
          this.textareaTarget.value = restoredText || ''
          this._renderReviewQuoteChips()
          this._updateSubmitButton()
        }
        this._persistFailedSubmissionDraft(submittedDraft)
        settlementUi = showSubmissionError(this, error, 'Failed to submit comment')
      })
      .finally(() => {
        this._drafts._pendingDraftSubmissions.delete(submittedDraft)
        inFlightSends.delete(sendKey)
        this._hasRetried = false
        this.setSendingState(false)
        if (
          !submittedDraft.invalidated &&
          submittedDraft.namespace === chatDrafts.namespace()
        ) {
          this._restoreStashedDraft(submittedText)
        } else {
          this._drafts._stashedDraft = null
        }
        const announceSettlement = (failed) => {
          this.element.dispatchEvent(new CustomEvent('comments--form:submit-settled', {
            detail: { submissionId: commandSubmissionId, failed: failed === true },
          }))
        }
        settlementUi.then(announceSettlement, announceSettlement)
      })
  }

  // A plain click selects a message, so selections pile up by accident. Sending
  // means the user has moved on from them: drop the selection and its action bar.
  _clearMessageSelection() {
    const listCtrl = this.listController
    if (listCtrl?.selection?.size > 0) listCtrl.clearSelection()
  }

  handleCancel(event) {
    event.preventDefault()
    this.resetForm()
    this._restoreDraft()
  }

  handleSearch(event) {
    event.preventDefault()
    const query = this.textareaTarget.value.trim()
    this.listController?.applySearchQuery(query || null)
  }

  handleVoiceToggle(event) { return voice.handleVoiceToggle(this, event) }
  setupSpeechRecognition() { return voice.setupSpeechRecognition(this) }
  startSpeechRecognition() { return voice.startSpeechRecognition(this) }
  stopSpeechRecognition() { return voice.stopSpeechRecognition(this) }
  tryStartRecognition() { return voice.tryStartRecognition(this) }
  handleRecognitionStart() { return voice.handleRecognitionStart(this) }
  handleRecognitionEnd() { return voice.handleRecognitionEnd(this) }
  handleRecognitionResult(event) { return voice.handleRecognitionResult(this, event) }
  handleRecognitionError() { return voice.handleRecognitionError(this) }
  updateVoiceButton(active) { return voice.updateVoiceButton(this, active) }
  teardownSpeechRecognition() { return voice.teardownSpeechRecognition(this) }
  handleImageButtonClick(event) { return attachments.handleImageButtonClick(this, event) }
  handleImageChange() { return attachments.handleImageChange(this) }
  handlePaste(event) { return attachments.handlePaste(this, event) }
  handleDragOver(event) { return attachments.handleDragOver(this, event) }
  handleDrop(event) { return attachments.handleDrop(this, event) }
  insertCreativeLinks(creatives) { return attachments.insertCreativeLinks(this, creatives) }
  extractImageFiles(dataTransfer) { return attachments.extractImageFiles(dataTransfer) }
  hasImageFromDataTransfer(dataTransfer) { return attachments.hasImageFromDataTransfer(this, dataTransfer) }
  setImageFiles(files) { return attachments.setImageFiles(this, files) }
  currentImageFiles() { return attachments.currentImageFiles(this) }
  clearImageAttachments() { return attachments.clearImageAttachments(this) }
  removeImageAttachment(index) { return attachments.removeImageAttachment(this, index) }
  updateAttachmentList() { return attachments.updateAttachmentList(this) }
  _appendPendingReview(formData) { return quotes._appendPendingReview(this, formData) }
  appendReviewQuote(...args) { return quotes.appendReviewQuote(this, ...args) }
  _commitActiveQuote() { return quotes._commitActiveQuote(this) }

  // Send a single question quote immediately as a standalone comment.
  _sendQuestionQuote(quote) {
    const sendKey = sendKeyFor(this.creativeId)
    if (this.sending || inFlightSends.has(sendKey) || !this.creativeId) return
    inFlightSends.add(sendKey)
    this._clearMessageSelection()

    const store = this._reviewStore
    const content = store.buildQuestionContent(quote)

    store.remove(quote.id)
    this.textareaTarget.value = store.hasActive ? '' : store.summary

    if (store.isEmpty) {
      this._restoreOrdinaryDraft()
    } else if (!store.hasActive) {
      this.textareaTarget.placeholder = this._getI18nText('reviewSummaryPlaceholder', 'Overall comment (optional)...')
    }
    this._renderReviewQuoteChips()
    this._updateSubmitButton()

    // Send as a question comment with quoted_comment_id preserved + review_type=question
    this.sending = true
    const formData = new FormData()
    formData.append('comment[content]', content)
    formData.append('comment[review_type]', 'question')
    applyQuoteTarget(formData, { ...quote, quotes: [quote] })
    if (this.privateCheckboxTarget?.checked) formData.append('comment[private]', '1')
    appendRunOptions(this.formTarget, formData)
    // Same destination as an ordinary send, so an inbox question goes to the shown target.
    appendCommentDestination(formData, this)

    const chat = this.application.getControllerForElementAndIdentifier(this.element, 'comments--inbox-chat')
    const routed = chat?.ownInbox && !this._attentionReply && String(this.currentTopicId) === this.element.dataset.inboxMainId
    if (routed) setRoute(formData, { title: chat.labelsValue.new_topic })
    const send = buildCommentRequest(this.creativeId, formData)
    let destination
    const doFetch = () => send().then(response => {
      if (routed && response.ok) destination = response.headers.get('X-Inbox-Topic')
      return response
    })

    this.focusTextarea({ explicit: true })
    // Returned so the slide chat (review_quote_suspension) can tell when it settles.
    return doFetch()
      .then((response) => parseCommentRequestResponse(response, doFetch, this))
      .then((html) => {
        if (destination) {
          if (chat.ownInbox) openRoute(this, { topic_id: destination })
          return
        }
        this.renderCommentHtml(html)
        const listCtrl = this.application.getControllerForElementAndIdentifier(
          document.querySelector('[data-controller~="comments--list"]'), 'comments--list'
        )
        if (listCtrl) {
          listCtrl.scrollToBottom()
          listCtrl.updateStickiness()
          listCtrl.markCommentsRead()
        }
      })
      .catch((error) => {
        if (sendKey === sendKeyFor(this.creativeId)) quotes.returnFailedQuestion(this, quote)
        showSubmissionError(this, error, 'Failed to send question')
      })
      .finally(() => {
        inFlightSends.delete(sendKey)
        this._hasRetried = false
        this.sending = false
      })
  }

  _renderReviewQuoteChips() {
    const container = this.reviewQuotesContainerTarget
    const store = this._reviewStore
    container.replaceChildren()

    if (store.isEmpty) {
      container.style.display = 'none'
      return
    }

    container.style.display = ''
    store.quotes.forEach((quote) => {
      const chip = document.createElement('div')
      chip.className = 'review-quote-chip'
      if (store.activeId === null || quote.id === store.activeId) {
        chip.classList.add('review-quote-chip--highlighted')
      }

      // Type toggle (review / question)
      const typeToggle = document.createElement('button')
      typeToggle.type = 'button'
      typeToggle.className = `review-quote-type-toggle review-quote-type-toggle--${quote.type}`
      typeToggle.textContent = quote.type === 'question'
        ? this._getI18nText('reviewTypeQuestion', '❓')
        : this._getI18nText('reviewTypeReview', '💬')
      typeToggle.title = quote.type === 'question'
        ? this._getI18nText('reviewTypeQuestionLabel', 'Question')
        : this._getI18nText('reviewTypeReviewLabel', 'Review')
      typeToggle.addEventListener('click', (e) => {
        e.stopPropagation()
        store.toggleType(quote.id)
        this._renderReviewQuoteChips()
        this._updateSubmitButton()
      })

      // Quote text
      const textSpan = document.createElement('span')
      textSpan.className = 'review-quote-chip-text'
      const preview = quote.text.length > 60
        ? quote.text.substring(0, 60) + '…'
        : quote.text
      textSpan.textContent = preview
      textSpan.title = quote.text
      if (quote.creativeId) textSpan.prepend(creativeQuoteSource(quote, this._getI18nText('creativeQuotePrefix', 'Doc')))

      // Click chip to edit its feedback
      textSpan.addEventListener('click', () => {
        if (quote.id === store.activeId) {
          // A programmatic list scroll drops the prev-message anchor so the next
          // previous-message click resolves from the quoted comment now in view.
          scrollToQuoteSource(quote, () => this.listController?.notifyProgrammaticScroll())
          return
        }
        store.saveTextarea(this.textareaTarget.value)
        store.activate(quote.id)
        this.textareaTarget.value = quote.feedback || ''
        this.textareaTarget.placeholder = this._getI18nText('reviewFeedbackPlaceholder', 'Write feedback for this quote...')
        this._renderReviewQuoteChips()
        this._updateSubmitButton()
        this.focusTextarea({ explicit: true })
      })

      // Feedback preview (shown when not active and has feedback)
      const feedbackSpan = document.createElement('span')
      feedbackSpan.className = 'review-quote-chip-feedback'
      if (quote.feedback && quote.id !== store.activeId) {
        const fbPreview = quote.feedback.length > 40
          ? quote.feedback.substring(0, 40) + '…'
          : quote.feedback
        feedbackSpan.textContent = `→ ${fbPreview}`
      }

      // Remove button
      const removeBtn = document.createElement('button')
      removeBtn.type = 'button'
      removeBtn.className = 'review-quote-chip-remove'
      removeBtn.textContent = '×'
      removeBtn.title = 'Remove'
      removeBtn.addEventListener('click', (e) => {
        e.stopPropagation()
        const wasActive = quote.id === store.activeId
        store.remove(quote.id)
        if (wasActive) this.textareaTarget.value = store.summary
        if (store.isEmpty) {
          this._restoreOrdinaryDraft()
        } else if (!store.hasActive) {
          this.textareaTarget.placeholder = this._getI18nText('reviewSummaryPlaceholder', 'Overall comment (optional)...')
        }
        this._renderReviewQuoteChips()
        this._updateSubmitButton()
      })

      chip.appendChild(typeToggle)
      chip.appendChild(textSpan)
      if (quote.feedback && quote.id !== store.activeId) {
        chip.appendChild(feedbackSpan)
      }
      chip.appendChild(removeBtn)
      container.appendChild(chip)
    })
  }

  _updateSubmitButton() { return quotes._updateSubmitButton(this) }
  _restoreOrdinaryDraft() { return quotes._restoreOrdinaryDraft(this) }
  _getI18nText(key, fallback) { return quotes._getI18nText(this, key, fallback) }
  _defaultPlaceholder() { return quotes._defaultPlaceholder(this) }

  // --- Inbox inline reply mode ---

  get _isInboxSystemTopic() {
    return this._isInbox && this._systemTopicId &&
      String(this.currentTopicId) === String(this._systemTopicId)
  }

  _updateInboxReplyMode(options) { updateInboxReplyMode(this, options) }

  // A message's own Reply button in the inbox System topic (comment#replyInInbox).
  pinInboxReplyTarget(item) { return pinInboxReplyTarget(this, item) }

  // Called by a message when it is (re)rendered (comment#initialize).
  markInboxReplyTarget() { markInboxReplyTarget(this) }

  cancelQuote(options) { return quotes.cancelQuote(this, options) }

  renderCommentHtml(html, { replaceExisting = false } = {}) {
    const listElement = document.getElementById('comments-list')
    if (!listElement || !html) return

    const parser = new DOMParser()
    const doc = parser.parseFromString(html, 'text/html')
    const commentElement = doc.querySelector('.comment-item')
    if (!commentElement) return

    // A search-filtered list is the result set of a server-side query, and a
    // freshly posted comment carries no verdict on whether it matches. Splicing
    // it in drops an unrelated message among the results and — when there were
    // none — takes the "no results" notice with it, since removePlaceholder
    // below clears whatever empty state is on screen. Leave search and reload
    // the live list instead, the same exit the history-mode branch takes.
    // Edits are exempt: that comment is already in the result set, matching the
    // stream path, which blocks `append` but never `replace`/`remove`.
    const listCtrl = this.listController
    if (!replaceExisting && listCtrl?.manualSearchQuery) {
      listCtrl.resetToLatest()
      return
    }

    if (placeComment(listElement, commentElement)) this.removePlaceholder()

    // The submit response can win the race against its Turbo Stream echo. Keep
    // the All Messages read snapshot in step with this visible local append;
    // the stream then deduplicates without getting a second chance to do it.
    const addedTopic = listCtrl?.recordRenderedAllTopicWatermarks(
      commentElement,
      { includeNewTopics: !replaceExisting },
    )
    if (addedTopic) listCtrl?.reportRenderedAllTopics()
    renderMarkdownInContainer(commentElement)
    if (replaceExisting) {
      this.listController?.markCommentsRead()
    }
  }

  removePlaceholder() {
    const listElement = document.getElementById('comments-list')
    // Every empty-list state carries .comments-placeholder: the discovery
    // cards (#no-comments) and the no-search-results notice. Either can be on
    // screen when the user posts.
    listElement?.querySelectorAll('.comments-placeholder').forEach((el) => el.remove())
  }
}
