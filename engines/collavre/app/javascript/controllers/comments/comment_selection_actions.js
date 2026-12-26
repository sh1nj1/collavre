import { safeHtml } from '../../lib/html_escape.js'
import { setMessageSelection } from './message_selection'
import { installSelectionActions } from './resend_action'
import { writeDragData } from '../../lib/dnd/envelope'
import { attachBundleDragImage } from '../../lib/dnd/bundle_image'
import { alertDialog, confirmDialog } from '../../lib/utils/dialog'
import { hideCommentsOptimistically } from './optimistic_removal'

export function updateSelectionActionBar(owner) {
  // Remove existing bar
  const existing = owner.element.querySelector('.selection-action-bar')
  if (existing) existing.remove()

  if (owner.selection.size === 0) return

  const count = owner.selection.size
  const total = owner.listTarget.querySelectorAll('.comment-select-checkbox').length
  const allSelected = count === total
  const i18n = (key, fallback) => owner.element.dataset[key] || fallback

  const bar = document.createElement('div')
  bar.className = 'selection-action-bar'
  bar.innerHTML = safeHtml`
    <div class="selection-action-bar-main">
      <label class="selection-action-bar-select-all"><input type="checkbox" class="selection-action-bar-select-all-checkbox"> ${i18n('selectionSelectAllText', 'All')}</label>
      <span class="selection-action-bar-count">${i18n('selectionCountText', '{count}/{total}개 선택').replace('{count}', count).replace('{total}', total)}</span>
      <button type="button" class="selection-action-bar-btn selection-action-delete" title="${i18n('selectionDeleteText', 'Delete')}">🗑 ${i18n('selectionDeleteText', 'Delete')}</button>
      <button type="button" class="selection-action-bar-btn selection-action-merge" title="${i18n('selectionMergeText', 'Merge')}">🔗 ${i18n('selectionMergeText', 'Merge')}</button>
      <button type="button" class="selection-action-bar-btn selection-action-move" title="${i18n('selectionMoveText', 'Move')}">📤 ${i18n('selectionMoveText', 'Move')}</button>
      <button type="button" class="selection-action-bar-btn selection-action-topic" title="${i18n('selectionTopicMoveText', 'Move to topic')}">🏷 ${i18n('selectionTopicMoveText', 'Move to topic')}</button>
      <button type="button" class="selection-action-bar-btn selection-action-branch" title="${i18n('selectionBranchText', 'Branch')}">🌿 ${i18n('selectionBranchText', 'Branch')}</button>
      <button type="button" class="selection-action-bar-close" title="${i18n('selectionCloseText', 'Cancel')}">✕</button>
    </div>
    <div class="selection-action-bar-hint no-touch">
      💡 ${i18n('selectionDragHintText', 'Drag & drop to move to topic')}
    </div>
  `

  installSelectionActions(owner, bar)

  // Set indeterminate state if partially selected
  const selectAllCheckbox = bar.querySelector('.selection-action-bar-select-all-checkbox')
  selectAllCheckbox.checked = allSelected
  bar.querySelector('.selection-action-merge').disabled = count < 2
  selectAllCheckbox.indeterminate = !allSelected

  // Select All toggle handler
  selectAllCheckbox.addEventListener('change', () => {
    if (selectAllCheckbox.checked) {
      owner.selectAll()
    } else {
      owner.clearSelection()
    }
  })



  const typingRow = owner.element.querySelector('#typing-indicator-row') || owner.element.querySelector('#typing-indicator')
  if (typingRow) {
    typingRow.parentNode.insertBefore(bar, typingRow)
  } else {
    owner.element.appendChild(bar)
  }
}

export async function deleteSelectedComments(owner) {
  if (owner.selection.size === 0) return
  const confirmText = owner.element.dataset.batchDeleteConfirmText || 'Are you sure you want to delete the selected messages?'
  if (!(await confirmDialog(confirmText, { danger: true }))) return

  const removal = hideCommentsOptimistically(Array.from(owner.selection))
  try {
    const response = await fetch(`/creatives/${owner.creativeId}/comments/batch_destroy`, {
      method: 'DELETE',
      headers: {
        'X-CSRF-Token': document.querySelector('meta[name=csrf-token]').content,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ comment_ids: removal.ids }),
    })
    if (response.ok) {
      removal.commit()
      owner.clearSelection()
    } else {
      removal.restore()
      const data = await response.json().catch(() => ({}))
      alertDialog(data.error || 'Failed to delete comments')
    }
  } catch (error) {
    removal.restore()
    console.error('Error deleting comments:', error)
    alertDialog('Failed to delete comments')
  }
}

export async function mergeSelectedComments(owner) {
  if (owner.selection.size < 2) return
  const confirmText = owner.element.dataset.mergeConfirmText || 'Merge the selected messages into one?'
  if (!(await confirmDialog(confirmText, { danger: true }))) return

  const commentIds = Array.from(owner.selection)
  try {
    const response = await fetch(`/creatives/${owner.creativeId}/comments/merge`, {
      method: 'POST',
      headers: {
        'X-CSRF-Token': document.querySelector('meta[name=csrf-token]').content,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ comment_ids: commentIds }),
    })
    if (response.ok || response.status === 202) {
      owner.clearSelection()
      // Job is async — the merged comment will update via broadcast
    } else {
      const data = await response.json().catch(() => ({}))
      alertDialog(data.error || 'Failed to merge comments')
    }
  } catch (error) {
    console.error('Error merging comments:', error)
    alertDialog('Failed to merge comments')
  }
}

export async function branchSelectedComments(owner) {
  if (owner.selection.size === 0) return

  const commentIds = Array.from(owner.selection)
  try {
    const body = { comment_ids: commentIds }
    if (owner.currentTopicId) body.topic_id = owner.currentTopicId

    const response = await fetch(`/creatives/${owner.creativeId}/comments/branch`, {
      method: 'POST',
      headers: {
        'X-CSRF-Token': document.querySelector('meta[name=csrf-token]').content,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(body),
    })
    if (response.ok) {
      const data = await response.json()
      owner.clearSelection()
      // Switch to the new branched topic
      if (data.topic?.id) {
        owner.switchToTopic(data.topic.id)
      }
    } else {
      const data = await response.json().catch(() => ({}))
      alertDialog(data.error || 'Failed to branch comments')
    }
  } catch (error) {
    console.error('Error branching comments:', error)
    alertDialog('Failed to branch comments')
  }
}

export function updateDraggableState(owner) {
  owner.listTarget.querySelectorAll('.comment-item').forEach((item) => {
    const checkbox = item.querySelector('.comment-select-checkbox')
    if (checkbox?.checked) {
      item.setAttribute('draggable', 'true')
    } else {
      item.removeAttribute('draggable')
    }
  })
}

export function handleDragStart(owner, event) {
  const item = event.target.closest('.comment-item')
  if (!item || owner.selection.size === 0) {
    event.preventDefault()
    return
  }

  // Include all selected comment IDs
  const commentIds = Array.from(owner.selection)
  writeDragData(event.dataTransfer, { kind: 'comments', ids: commentIds, payload: {} })
  event.dataTransfer.effectAllowed = 'move'

  // Add visual feedback
  owner.listTarget.classList.add('dragging-comments')

  // Create bundle drag image for multi-select
  if (commentIds.length > 1) {
    const bodyEl = item.querySelector('.comment-body')
    const text = bodyEl ? bodyEl.textContent.trim() : ''
    attachBundleDragImage(event, commentIds.length, text)
  }
}

export async function handleMoveToTopic(owner, event) {
  const { commentIds, targetTopicId } = event.detail
  if (!commentIds || commentIds.length === 0 || !owner.creativeId) return

  try {
    const response = await fetch(`/creatives/${owner.creativeId}/comments/move`, {
      method: 'POST',
      headers: {
        'X-CSRF-Token': document.querySelector('meta[name=csrf-token]').content,
        'Content-Type': 'application/json',
        Accept: 'application/json'
      },
      body: JSON.stringify({
        comment_ids: commentIds,
        target_topic_id: targetTopicId
      })
    })

    if (response.ok) {
      owner.clearSelection()
      owner.loadInitialComments()
    } else {
      const data = await response.json()
      alertDialog(data.error || owner.element.dataset.moveErrorText || 'Failed to move comments')
    }
  } catch (error) {
    console.error('Error moving comments to topic:', error)
    alertDialog(owner.element.dataset.moveErrorText || 'Failed to move comments')
  }
}

export function notifySelectionChange(owner) {
  owner.updateFirstMessageButton()
  const size = owner.selection.size
  owner.formController?.onSelectionChanged({ size, moving: owner.movingComments })
}

export function selectAll(owner) {
  owner.selectCheckboxes(owner.listTarget.querySelectorAll('.comment-select-checkbox'))
}

export function selectCheckboxes(owner, checkboxes) {
  for (const checkbox of checkboxes) {
    if (checkbox.checked) continue
    checkbox.checked = true
    setMessageSelection(checkbox, owner.selection)
  }
  owner.notifySelectionChange()
  owner.updateSelectionActionBar()
}

export function clearSelection(owner) {
  owner.selection.clear()
  owner.listTarget.querySelectorAll('.comment-select-checkbox').forEach((checkbox) => {
    checkbox.checked = false
    const item = checkbox.closest('.comment-item')
    if (item) item.classList.remove('selected-for-move')
  })
  owner.notifySelectionChange()
  // Remove action bar
  const bar = owner.element.querySelector('.selection-action-bar')
  if (bar) bar.remove()
}

// Move Modal Logic
export function openMoveModal(owner, event) {
  if (owner.movingComments) return
  if (owner.selection.size === 0) {
    alertDialog(owner.element.dataset.moveNoSelectionText || "No Selection")
    return
  }
  owner.movingComments = true
  owner.notifySelectionChange()

  // Reuse the existing link-creative-modal and its controller
  const modal = document.getElementById('link-creative-modal')
  if (!modal) {
    console.error('link-creative-modal not found')
    owner.movingComments = false
    owner.notifySelectionChange()
    return
  }

  const controller = owner.application.getControllerForElementAndIdentifier(modal, 'link-creative')
  if (!controller) {
    console.error('link-creative controller not found')
    owner.movingComments = false
    owner.notifySelectionChange()
    return
  }

  const btnRect = event.currentTarget.getBoundingClientRect()
  controller.open(
    btnRect,
    (item) => {
      // onSelect — move comments to selected creative
      owner.moveSelectedComments(item)
    },
    () => {
      // onClose
      owner.movingComments = false
      owner.notifySelectionChange()
    }
  )
}

export async function moveSelectedComments(owner, target) {
  // Captured before asking, so the move matches what the user confirmed.
  const commentIds = Array.from(owner.selection)
  const creativeId = owner.creativeId
  const values = { '{count}': commentIds.length, '{target}': target.label }
  const confirmText = (owner.element.dataset.moveConfirmText || 'Move {count} selected message(s) to "{target}"?')
    .replace(/\{count\}|\{target\}/g, (key) => values[key])
  if (!(await confirmDialog(confirmText))) {
    owner.movingComments = false
    return
  }

  return fetch(`/creatives/${creativeId}/comments/move`, {
    method: 'POST',
    headers: { 'X-CSRF-Token': document.querySelector('meta[name=csrf-token]').content, 'Content-Type': 'application/json', Accept: 'application/json' },
    body: JSON.stringify({ comment_ids: commentIds, target_creative_id: target.id })
  }).then(r => r.ok ? r.json() : Promise.reject())
    .then(() => {
      owner.clearSelection()
      owner.loadInitialComments()
    })
    .catch(() => alertDialog(owner.element.dataset.moveErrorText))
    .finally(() => { owner.movingComments = false })
}
