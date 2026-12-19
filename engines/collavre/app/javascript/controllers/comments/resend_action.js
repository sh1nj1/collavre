import { canResend, exitResend, sourceMatches } from './resend_prefill'
import { alertDialog, confirmDialog } from '../../lib/utils/dialog'

function selectedOwnMessage(controller) {
  if (controller.selection.size !== 1) return null
  const id = Array.from(controller.selection)[0]
  const comment = document.getElementById(`comment_${id}`)
  return canResend(comment) ? id : null
}

export function installResendAction(controller, bar) {
  const button = document.createElement('button')
  button.type = 'button'
  button.className = 'selection-action-bar-btn selection-action-resend'
  button.textContent = controller.element.dataset.resendLabel
  button.title = controller.element.dataset.resendDescription
  button.disabled = !selectedOwnMessage(controller) || !!controller.resendingComment
  button.addEventListener('click', (event) => {
    event.stopPropagation()
    resendSelectedMessage(controller, button)
  })
  bar.querySelector('.selection-action-bar-close').before(button)
}

export function resendSelectedMessage(controller, button) {
  return resendMessage(controller, selectedOwnMessage(controller), button)
}

export function resendFromComposer(form) {
  if (!validSource(form, form.resendSource)) return
  return resendMessage(form.listController, form.resendSource.id, form.submitTarget, form)
}

async function confirmResend(controller, comment) {
  const list = controller.listTarget
  const scrollTop = list?.scrollTop
  const labels = controller.element.dataset
  // A same-topic refresh can replace the row while the dialog is open.
  // Follow its DOM id for highlighting only. Posting still rechecks the source.
  let highlighted = comment
  const observer = new MutationObserver(() => {
    const current = document.getElementById(comment.id)
    if (!current || current === highlighted || !list.contains(current)) return
    highlighted.classList.remove('resend-source')
    highlighted = current
    highlighted.classList.add('resend-source')
  })
  highlighted.classList.add('resend-source')
  if (list) observer.observe(list, { childList: true, subtree: true })
  try {
    controller.notifyProgrammaticScroll?.()
    comment.scrollIntoView?.({ block: 'center' })
    return await confirmDialog(labels.resendConfirmation, { danger: true, confirmText: labels.resendLabel })
  } finally {
    observer.disconnect()
    highlighted.classList.remove('resend-source')
    if (list && highlighted.isConnected) list.scrollTop = scrollTop
  }
}

async function postResend(controller, id, source) {
  const response = await fetch(`/creatives/${controller.creativeId}/comments/${id}/resend`, {
    method: 'POST',
    body: source ? JSON.stringify({ expected_source: source }) : undefined,
    headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': document.querySelector('meta[name=csrf-token]')?.content }
  })
  if (!response.ok) {
    const data = await response.json().catch(() => ({}))
    throw new Error(data.error || controller.element.dataset.resendFailed)
  }
}

function validSource(form, source) {
  if (sourceMatches(form, source)) return true
  if (form.resendSource === source) exitResend(form, true)
  return false
}

async function resendMessage(controller, id, button, form) {
  if (!id || controller.resendingComment) return
  controller.resendingComment = true
  button.disabled = true
  try {
    await confirmAndPost(controller, id, form)
  } catch (error) {
    alertDialog(error.message || controller.element.dataset.resendFailed)
  } finally {
    controller.resendingComment = false
    if (form && !form.sending) button.disabled = false
    controller.updateSelectionActionBar()
  }
}

async function confirmAndPost(controller, id, form) {
  const creativeId = controller.creativeId
  const topicId = controller.currentTopicId
  const sameTopic = () => controller.creativeId === creativeId && controller.currentTopicId === topicId
  const source = form?.resendSource
  const stillValid = () => form ? validSource(form, source) : selectedOwnMessage(controller) === id
  const comment = document.getElementById(`comment_${id}`)
  if (!await confirmResend(controller, comment)) return
  if (!sameTopic()) return
  if (!stillValid()) return
  await postResend(controller, id, source)
  if (!sameTopic()) return
  if (form && form.resendSource === source) exitResend(form, true)
  controller.clearSelection()
  controller.loadInitialComments()
}

export function installSelectionActions(controller, bar) {
  installResendAction(controller, bar)
    bar.querySelector('.selection-action-delete').addEventListener('click', (e) => { e.stopPropagation(); controller.deleteSelectedComments() })
    bar.querySelector('.selection-action-merge').addEventListener('click', (e) => { e.stopPropagation(); controller.mergeSelectedComments() })
    bar.querySelector('.selection-action-move').addEventListener('click', (e) => controller.openMoveModal(e))
    bar.querySelector('.selection-action-topic').addEventListener('click', (e) => controller.openTopicSearchPopup(e))
    bar.querySelector('.selection-action-branch').addEventListener('click', (e) => { e.stopPropagation(); controller.branchSelectedComments() })
    bar.querySelector('.selection-action-bar-close').addEventListener('click', () => controller.clearSelection())
}
