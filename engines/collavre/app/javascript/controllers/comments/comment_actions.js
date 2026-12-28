import { setListTopic } from './chat_topic_session'
import { approvalRequestOptions } from './approval_request_options'
import { copyTextToClipboard } from '../../utils/clipboard'
import creativesApi from '../../lib/api/creatives'
import { renderCreativeTree, dispatchCreativeTreeUpdated } from '../../creatives/tree_renderer'
import { alertDialog, confirmDialog } from '../../lib/utils/dialog'

export function copyCommentLink(owner, button) {
  let url = button.getAttribute('data-comment-url')
  const commentId = button.getAttribute('data-comment-id')
  if (!url && commentId && owner.creativeId) {
    const baseUrl = new URL(`${window.location.origin}/creatives/${owner.creativeId}`)
    baseUrl.searchParams.set('comment_id', commentId)
    if (owner.currentTopicId) {
      baseUrl.searchParams.set('topic_id', owner.currentTopicId)
    }
    // baseUrl.hash = `comment_${commentId}` // Hash handled by generic routing, but safe to add
    url = baseUrl.toString()
  }
  if (!url) return
  const commentElement = button.closest('.comment-item')
  copyTextToClipboard(url)
    .then(() => owner.showCopyFeedback(commentElement, owner.element.dataset.copyLinkSuccessText))
    .catch(() => owner.showCopyFeedback(commentElement, owner.element.dataset.copyLinkErrorText))
}

export function showCopyFeedback(owner, commentElement, message) {
  if (!commentElement || !message) return
  const existing = commentElement.querySelector('.comment-copy-notice')
  if (existing) existing.remove()
  const notice = document.createElement('div')
  notice.className = 'comment-copy-notice'
  notice.textContent = message
  commentElement.appendChild(notice)
  requestAnimationFrame(() => {
    notice.classList.add('visible')
  })
  setTimeout(() => notice.classList.remove('visible'), 2000)
  setTimeout(() => notice.remove(), 2400)
}

export function switchToTopic(owner, topicId) {
  if (!topicId) return
  const topicsController = owner.popupController?.topicsController
  if (topicsController?.selectTopic) {
    topicsController.selectTopic(topicId, { userInitiated: true })
  } else {
    setListTopic(owner, topicId)
    owner.resetToLatest()
  }
}

export function topicQueryString(owner) {
  return owner.currentTopicId ? `?topic_id=${encodeURIComponent(owner.currentTopicId)}` : ''
}

// API Methods

export async function convertComment(owner, button) {
  // ... (Existing logic) ...
  if (!(await confirmDialog(owner.element.dataset.convertConfirmText))) return
  const commentId = button.getAttribute('data-comment-id')
  const reportFailure = () => alertDialog(owner.element.dataset.convertErrorText)
  fetch(`/creatives/${owner.creativeId}/comments/${commentId}/convert`, {
    method: 'POST',
    headers: { 'X-CSRF-Token': document.querySelector('meta[name=csrf-token]').content },
  }).then((response) => {
    if (!response.ok) return reportFailure()
    // Conversion usually converts to creative, so maybe reload or redirect?
    // Original code reloaded initial comments. Safe to do:
    owner.loadInitialComments()
    owner.reloadCreativeChildren()
  }, reportFailure)
}

export function reloadCreativeChildren(owner) {
  if (!owner.creativeId) return Promise.resolve()
  const container = document.getElementById(`creative-children-${owner.creativeId}`)
  const loadUrl = container?.dataset?.loadUrl
  if (!container || !loadUrl) {
    owner.reloadCreativeTree()
    return Promise.resolve()
  }

  return creativesApi.loadChildren(loadUrl).then((data) => {
    const nodes = Array.isArray(data?.creatives) ? data.creatives : []
    renderCreativeTree(container, nodes, { replace: false })
    container.dataset.loaded = 'true'
    dispatchCreativeTreeUpdated(container)
  }).catch((error) => console.error('Failed to reload the children', error))
}

export function reloadCreativeTree(owner) {
  const treeElement = document.getElementById('creatives')
  if (!treeElement) return
  const controller = owner.application.getControllerForElementAndIdentifier(treeElement, 'creatives--tree')
  controller?.load?.()
}

export function decideComment(owner, button, action) {
  if (button.disabled) return
  button.disabled = true
  const commentId = button.getAttribute('data-comment-id')
  const topicQuery = owner.topicQueryString()
  fetch(`/creatives/${owner.creativeId}/comments/${commentId}/${action}${topicQuery}`, approvalRequestOptions(button))
    .then(r => r.ok ? r.text() : r.json().then(j => { throw new Error(j.error) }))
    .then(html => {
      if (!html) { button.disabled = false; return; }
      const existing = document.getElementById(`comment_${commentId}`)
      if (existing) existing.outerHTML = html
    })
    .catch(e => { alertDialog(e.message); button.disabled = false; })
}

export function editComment(owner, button) {
  const commentId = button.getAttribute('data-comment-id')
  const content = button.getAttribute('data-comment-content')
  const isPrivate = button.getAttribute('data-comment-private') === 'true'
  owner.formController?.startEditing({ id: commentId, content, private: isPrivate, notice: !!button.closest(".inbox-notice") })
}

export function updateCommentAction(owner, form) {
  // ... (Existing logic) ...
  // Simplified for brevity, assume keeping original logic structure
  const submitButton = form.querySelector('.save-comment-action-btn')
  if (submitButton) submitButton.disabled = true
  const textarea = form.querySelector('.comment-action-edit-textarea')
  const commentId = form.getAttribute('data-comment-id')

  const topicQuery = owner.topicQueryString()
  fetch(`/creatives/${owner.creativeId}/comments/${commentId}/update_action${topicQuery}`, {
    method: 'PATCH',
    headers: { 'X-CSRF-Token': document.querySelector('meta[name=csrf-token]').content, 'Content-Type': 'application/json' },
    body: JSON.stringify({ comment: { action: textarea.value } })
  }).then(r => r.ok ? r.text() : Promise.reject())
    .then(html => {
      const existing = document.getElementById(`comment_${commentId}`)
      if (existing) existing.outerHTML = html
    })
    .catch((error) => {
      console.error(error)
      alertDialog(owner.element.dataset.actionUpdateErrorText || 'Failed to update action')
    })
    .finally(() => { if (submitButton) submitButton.disabled = false })
}

export function openActionEditor(owner, container) {
  if (!container) return
  const json = container.querySelector('.comment-action-json')
  const md = container.querySelector('.comment-action-markdown')
  const form = container.querySelector('.comment-action-edit-form')
  const btn = container.querySelector('.edit-comment-action-btn')
  const txt = form?.querySelector('.comment-action-edit-textarea')
  if (!form || !txt) return
  if (json) txt.value = json.textContent || ''
  form.style.display = 'block'
  if (btn) btn.style.display = 'none'
  if (json) json.style.display = 'none'
  if (md) md.style.display = 'none'
  txt.focus()
}

export function closeActionEditor(owner, container) {
  if (!container) return
  const json = container.querySelector('.comment-action-json')
  const md = container.querySelector('.comment-action-markdown')
  const form = container.querySelector('.comment-action-edit-form')
  const btn = container.querySelector('.edit-comment-action-btn')
  if (form) form.style.display = 'none'
  if (json) json.style.display = ''
  if (md) md.style.display = ''
  if (btn) btn.style.display = ''
}
