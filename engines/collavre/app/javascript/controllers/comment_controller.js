import { cancelTask } from './comments/task_cancellation'
import { addCodeCopyButtons } from '../lib/utils/code_copy'
import { Controller } from "@hotwired/stimulus"
import { renderCommentMarkdown, renderMermaidDiagrams } from '../lib/utils/markdown'
import { addTableDownloadButtons } from '../lib/utils/table_download'
import QuoteSelectionPopup, { messageQuoteActionItems, startPickedSubTopic, watchMessageSelection } from '../lib/quote_selection_popup'
import { commentQuoteRanges } from '../lib/creative_quote'
import csrfFetch from '../lib/api/csrf_fetch'
import { alertDialog, confirmDialog } from '../lib/utils/dialog'
import { finishStream, isStreaming, trackStream } from './comments/comment_streams'

// Connects to data-controller="comment"
export default class extends Controller {
  static targets = ["ownerButton", "deleteButton", "approveButton", "denyButton", "actionApproveControls"]

  get _commentId() {
    return this.element.dataset.commentId
  }

  // --- Streaming state helpers ---

  get _isAiComment() {
    return this.element.dataset.aiUser === 'true'
  }

  // Server explicitly marked this broadcast as streaming (true) or done (false).
  // When no streaming local is provided the partial defaults to "false".
  get _serverStreaming() {
    return this.element.dataset.streaming === 'true'
  }

  // The server sent streaming: false explicitly — stream just ended.
  get _serverStreamingDone() {
    return this.element.dataset.streaming === 'false'
  }

  // Should we treat this comment as currently streaming?
  // True when the server says so OR a recent chunk preceded this replacement,
  // but NOT if the server explicitly signalled completion.
  _shouldStream(text) {
    if (!this._isAiComment || !text.trim()) return false
    if (this._serverStreamingDone) return false
    return this._serverStreaming || isStreaming(this._commentId)
  }

  _appendStreamingCursor(el) {
    const cursor = document.createElement('span')
    cursor.className = 'streaming-cursor'
    cursor.textContent = '▍'
    let target = el
    while (target.lastElementChild && target.lastElementChild.tagName !== 'BR') {
      target = target.lastElementChild
    }
    target.appendChild(cursor)
  }

  _restoreStream(contentElement, alreadyRendered) {
    if (!contentElement?.classList.contains('streaming')) return
    if (contentElement.querySelector('.streaming-dots')) {
      // A queued reply can wait longer than the chunk timeout.
      this._releaseStream = trackStream(this._commentId)
    } else if (!alreadyRendered || isStreaming(this._commentId)) {
      this._watchStream(contentElement)
    } else {
      contentElement.classList.remove('streaming')
      contentElement.querySelector('.streaming-cursor')?.remove()
    }
  }

  _watchStream(content) {
    this._releaseStream = trackStream(this._commentId, () => {
      content.dataset.rendering = 'true'
      content.classList.remove('streaming')
      content.querySelector('.streaming-cursor')?.remove()
      requestAnimationFrame(() => { content.dataset.rendering = 'false' })
    })
  }

  _renderMarkdown(contentElement, text) {
    contentElement.innerHTML = renderCommentMarkdown(text)
    addTableDownloadButtons(contentElement)
    renderMermaidDiagrams(contentElement)
  }

  // A re-rendered inbox reply target gets its highlight back.
  initialize() { this.findFormController()?.markInboxReplyTarget() }

  connect() {
    const contentElement = this.element.querySelector('.comment-content')
    const alreadyRendered = contentElement?.dataset.rendered === 'true'
    if (contentElement && !alreadyRendered) {
      contentElement.dataset.rendering = 'true'
      try {
        const text = contentElement.textContent || ''
        if (this._isAiComment && text.trim() === '...') {
          // Streaming placeholder — show animated dots
          contentElement.innerHTML = '<span class="streaming-dots"><span>.</span><span>.</span><span>.</span></span>'
          contentElement.classList.add('streaming')
        } else if (this._shouldStream(text)) {
          // Streaming content arrived — render markdown with cursor
          contentElement.innerHTML = renderCommentMarkdown(text)
          this._appendStreamingCursor(contentElement)
          contentElement.classList.add('streaming')
        } else {
          this._renderMarkdown(contentElement, text)
          contentElement.classList.remove('streaming')
          finishStream(this._commentId)
        }
        contentElement.dataset.rendered = 'true'
      } finally {
        requestAnimationFrame(() => { contentElement.dataset.rendering = 'false' })
      }
    }

    this._restoreStream(contentElement, alreadyRendered)

    const actionMarkdownElement = this.element.querySelector('.comment-action-markdown')
    if (actionMarkdownElement && actionMarkdownElement.dataset.rendered !== 'true') {
      this._renderMarkdown(actionMarkdownElement, actionMarkdownElement.textContent || '')
      actionMarkdownElement.dataset.rendered = 'true'
    }

    addCodeCopyButtons(this.element, '.comment-content pre > code, .comment-action-markdown pre > code')

    // Text selection quote support
    this._unwatchSelection = watchMessageSelection(this)

    this.currentUserId = document.body.dataset.currentUserId
    const { userId: commentAuthorId, creativeOwnerId } = this.element.dataset
    const isAdmin = document.body.dataset.systemAdmin === 'true'
    const isOwner = this.currentUserId && commentAuthorId && this.currentUserId === commentAuthorId
    const isCreativeOwner = this.currentUserId && creativeOwnerId && this.currentUserId === creativeOwnerId

    if (isOwner) {
      this.ownerButtonTargets.forEach((button) => {
        button.classList.remove('comment-owner-only')
      })
    }

    // Show delete button if user is comment author, creative owner, or admin
    if (isOwner || isCreativeOwner || isAdmin) {
      this.deleteButtonTargets.forEach((button) => {
        button.classList.remove('comment-delete-hidden')
      })
    }

    this.showApprovalControls(isAdmin)
  }

  showApprovalControls(isAdmin) {
    // Gate decisions belong exclusively to the designated approver.
    const hasPendingAction = this.element.dataset.hasPendingAction === 'true'
    const approverId = this.element.dataset.approverId
    const isApprover = this.currentUserId && approverId && this.currentUserId === approverId
    const canApprove = hasPendingAction && (isApprover || (isAdmin && this.element.dataset.approvalGate !== 'true'))

    if (canApprove) {
      const controls = [...this.approveButtonTargets, ...this.denyButtonTargets, ...this.actionApproveControlsTargets]
      controls.forEach((control) => control.classList.remove('comment-approve-hidden'))
    }
  }

  async cancelTask(event) {
    event.preventDefault()
    event.stopPropagation()
    const button = event.currentTarget
    const { taskId } = button.dataset
    if (!taskId || button.disabled) return
    button.disabled = true
    try {
      const response = await cancelTask(taskId)
      button.disabled = response.ok
    } catch {
      button.disabled = false
    }
  }

  triggerReactionPicker(event) {
    event.preventDefault()
    event.stopPropagation()

    // Dispatch event for global picker
    const customEvent = new CustomEvent('reaction-picker:open', {
      detail: {
        controller: this,
        target: event.currentTarget
      },
      bubbles: true
    })
    window.dispatchEvent(customEvent)
  }

  toggleReaction(event) {
    event.preventDefault()
    const button = event.currentTarget
    const emoji = button.dataset.emoji
    if (!emoji) return

    const reacted = button.dataset.reacted === 'true'
    this.submitReaction(emoji, reacted)
  }

  async submitReaction(emoji, reacted) {
    const creativeId = this.element.dataset.creativeId
    const commentId = this.element.dataset.commentId
    if (!creativeId || !commentId) return

    const url = new URL(`/creatives/${creativeId}/comments/${commentId}/reactions`, window.location.origin)
    const method = reacted ? 'DELETE' : 'POST'
    const headers = {
      'Accept': 'application/json'
    }
    const options = { method, headers }

    if (method === 'POST') {
      options.headers['Content-Type'] = 'application/json'
      options.body = JSON.stringify({ emoji })
    } else {
      url.searchParams.set('emoji', emoji)
    }

    try {
      const response = await csrfFetch(url.toString(), options)
      if (!response.ok) {
        throw new Error('Failed to update reaction')
      }

      const data = await response.json()
      this.updateReactionsUI(data)
    } catch (error) {
      alertDialog(error?.message || 'Failed to update reaction')
    }
  }

  disconnect() {
    this._releaseStream?.()
    this._unwatchSelection?.()
    this._quotePopup?.destroy()
    this._quotePopup = null
  }

  // Shows the review / ask popup below a selection within this comment's content.
  // An open popup is left alone otherwise: on touch, tapping it can clear the
  // selection first, and an outside touch already closes it.
  offerReviewPopup(options) {
    const selectedText = this._getSelectedTextInContent()
    if (!selectedText) return

    const range = window.getSelection().getRangeAt(0)
    this._pendingQuoteRanges = commentQuoteRanges(this.element, range)
    this.showReviewPopup(range.getBoundingClientRect(), selectedText, options)
  }

  showReviewPopup(anchorRect, selectedText, options) {
    const commentsPopup = this.element.closest('#comments-popup')
    if (!this._quotePopup) {
      this._quotePopup = new QuoteSelectionPopup({
        container: commentsPopup || document.body,
        onPick: (type) => this.pickQuoteAction(type),
      })
    }
    this._pendingQuoteText = selectedText
    this._quotePopup.show(anchorRect, messageQuoteActionItems(this.element, commentsPopup), options)
  }

  pickQuoteAction(type) {
    const commentId = this.element.dataset.commentId
    const ranges = this._pendingQuoteRanges
    // Clear the message selection before focus so WebKit keeps the typing caret.
    window.getSelection().removeAllRanges()
    if (!startPickedSubTopic(this, type, this._pendingQuoteText, ranges)) {
      this.findFormController()?.appendReviewQuote(commentId, this._pendingQuoteText, { type, ranges })
    }
    this.hideReviewPopup()
  }

  hideReviewPopup() {
    this._quotePopup?.hide()
  }

  findFormController() {
    const popup = this.element.closest('#comments-popup')
    if (!popup) return null
    return this.application.getControllerForElementAndIdentifier(popup, 'comments--form')
  }

  startSubTopic() { startPickedSubTopic(this, 'sub_topic') }

  // Inbox System topic: answer this message instead of the latest notification.
  replyInInbox() { this.findFormController()?.pinInboxReplyTarget(this.element) }

  _getSelectedTextInContent() {
    const selection = window.getSelection()
    if (!selection || selection.isCollapsed) return null

    const text = selection.toString().trim()
    if (!text) return null

    const contentEl = this.element.querySelector('.comment-content')
    if (!contentEl) return null

    const range = selection.getRangeAt(0)
    if (!contentEl.contains(range.commonAncestorContainer)) return null

    return text
  }

  // Selection change listener and replace button logic removed — unified into review

  updateReactionsUI(reactionsData) {
    let reactionsContainer = this.element.querySelector('.comment-reactions')

    // 1. If no reactions, remove container and return
    if (!reactionsData || reactionsData.length === 0) {
      if (reactionsContainer) {
        reactionsContainer.remove()
      }
      return
    }

    // 2. If reactions exist but container doesn't, create it
    let reactionsList
    if (!reactionsContainer) {
      reactionsContainer = document.createElement('div')
      reactionsContainer.className = 'comment-reactions'

      reactionsList = document.createElement('div')
      reactionsList.className = 'comment-reaction-list'
      reactionsContainer.appendChild(reactionsList)

      // Insert after attachments if present, otherwise after content
      const attachmentsElement = this.element.querySelector('.comment-attachments')
      const contentElement = this.element.querySelector('.comment-content')

      if (attachmentsElement) {
        attachmentsElement.insertAdjacentElement('afterend', reactionsContainer)
      } else if (contentElement) {
        contentElement.insertAdjacentElement('afterend', reactionsContainer)
      } else {
        this.element.appendChild(reactionsContainer)
      }
    } else {
      reactionsList = reactionsContainer.querySelector('.comment-reaction-list')
      if (!reactionsList) {
        reactionsList = document.createElement('div')
        reactionsList.className = 'comment-reaction-list'
        reactionsContainer.appendChild(reactionsList)
      }
    }

    // 3. Clear existing list (Add button is elsewhere now, safe to clear)
    reactionsList.replaceChildren()

    // 4. Append new reaction buttons
    reactionsData.forEach(reaction => {
      const { emoji, count, user_ids } = reaction

      const button = document.createElement('button')
      button.className = 'comment-reaction'
      button.type = 'button'
      button.dataset.action = 'click->comment#toggleReaction'
      button.dataset.emoji = emoji

      const reacted = this.currentUserId && user_ids.map(String).includes(String(this.currentUserId))
      if (reacted) {
        button.classList.add('reacted')
        button.dataset.reacted = 'true'
      } else {
        button.dataset.reacted = 'false'
      }

      const emojiSpan = document.createElement('span')
      emojiSpan.className = 'comment-reaction-emoji'
      emojiSpan.textContent = emoji
      button.appendChild(emojiSpan)

      const countSpan = document.createElement('span')
      countSpan.className = 'comment-reaction-count'
      if (count > 1) {
        countSpan.classList.add('is-visible')
      }
      countSpan.textContent = count
      button.appendChild(countSpan)

      reactionsList.appendChild(button)
    })
  }

  async restoreSnapshot(event) {
    const button = event.currentTarget
    const snapshotId = button.dataset.snapshotId
    const creativeId = button.dataset.creativeId
    const confirmText = button.dataset.confirmText || 'Restore original messages?'

    if (!(await confirmDialog(confirmText, { danger: true }))) return

    button.disabled = true
    try {
      const response = await csrfFetch(`/creatives/${creativeId}/comments/snapshots/${snapshotId}/restore`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
        },
      })
      if (response.ok) {
        // Restored comments will appear via ActionCable broadcast;
        // the summary comment (this one) will be destroyed via broadcast too
      } else {
        const data = await response.json().catch(() => ({}))
        alertDialog(data.error || 'Failed to restore')
        button.disabled = false
      }
    } catch (error) {
      console.error('Error restoring snapshot:', error)
      alertDialog('Failed to restore')
      button.disabled = false
    }
  }
}
