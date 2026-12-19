// @ts-check
import { exitResend } from './resend_prefill'
import { insertMarkdownLinks } from './message_link_drop'
import { getDragKind } from '../../lib/dnd/envelope'
import { wrapHtmlInCodeBlocks } from '../../lib/html_code_block_wrapper'

/**
 * @typedef {object} Composer
 * @property {HTMLInputElement} imageInputTarget
 * @property {HTMLTextAreaElement} textareaTarget
 * @property {HTMLElement} attachmentListTarget
 * @property {File[] | null} cachedImageFiles
 * @property {() => File[]} currentImageFiles
 * @property {(files: File[]) => void} setImageFiles
 * @property {(transfer: DataTransfer | null) => File[]} extractImageFiles
 * @property {(transfer: DataTransfer | null) => boolean} hasImageFromDataTransfer
 * @property {() => void} updateAttachmentList
 * @property {(index: number) => void} removeImageAttachment
 */

/**
 * @param {Composer} owner
 * @param {Event} event
 */
export function handleImageButtonClick(owner, event) {
  event.preventDefault()
  owner.cachedImageFiles = owner.currentImageFiles()
  owner.imageInputTarget?.click()
}

/** @param {Composer} owner */
export function handleImageChange(owner) {
  if (!owner.imageInputTarget) return
  const newFiles = Array.from(owner.imageInputTarget.files || [])
  const existingFiles = owner.cachedImageFiles ?? []
  owner.setImageFiles([...existingFiles, ...newFiles])
  owner.cachedImageFiles = null
  owner.updateAttachmentList()
}

/**
 * @param {Composer} owner
 * @param {ClipboardEvent} event
 */
export function handlePaste(owner, event) {
  const clipboardData = event.clipboardData
  if (!clipboardData) return

  const text = clipboardData.getData('text/plain') || clipboardData.getData('text')
  if (!text) return

  const { changed, result } = wrapHtmlInCodeBlocks(text)
  if (!changed) return

  event.preventDefault()

  const textarea = owner.textareaTarget
  const start = textarea.selectionStart
  const end = textarea.selectionEnd
  const before = textarea.value.substring(0, start)
  const after = textarea.value.substring(end)
  // Ensure blank line before code fence if there's preceding text
  const separator = before.length > 0 && !before.endsWith('\n') ? '\n' : ''
  textarea.value = before + separator + result + after
  const cursorPos = start + separator.length + result.length
  textarea.setSelectionRange(cursorPos, cursorPos)
  textarea.dispatchEvent(new Event('input', { bubbles: true }))
}

/**
 * @param {Composer} owner
 * @param {DragEvent} event
 */
export function handleDragOver(owner, event) {
  if (getDragKind(event.dataTransfer) === 'creative' || owner.hasImageFromDataTransfer(event.dataTransfer)) {
    event.preventDefault()
    event.stopPropagation()
  }
}

/**
 * @param {Composer} owner
 * @param {DragEvent} event
 */
export function handleDrop(owner, event) {
  // Handle image drop
  const imageFiles = owner.extractImageFiles(event.dataTransfer)
  if (!imageFiles.length) return
  event.preventDefault()
  owner.setImageFiles([...owner.currentImageFiles(), ...imageFiles])
  owner.updateAttachmentList()
}

/**
 * @param {Composer} owner
 * @param {Array<{id: number | string, label: string}>} creatives
 */
export function insertCreativeLinks(owner, creatives) {
  insertMarkdownLinks(owner, creatives.map(({ id, label }) => `[${label}](/creatives/${id})`))
}

/** @param {DataTransfer | null} dataTransfer */
export function extractImageFiles(dataTransfer) {
  if (!dataTransfer) return []
  const files = Array.from(dataTransfer.files || []).filter((file) => file.type?.startsWith('image/'))
  if (files.length > 0) return files
  if (!dataTransfer.items) return []
  return Array.from(dataTransfer.items)
    .map((item) => (item.kind === 'file' ? item.getAsFile() : null))
    .filter((file) => file !== null)
    .filter((file) => file.type?.startsWith('image/'))
}

/**
 * @param {Composer} owner
 * @param {DataTransfer | null} dataTransfer
 */
export function hasImageFromDataTransfer(owner, dataTransfer) {
  return owner.extractImageFiles(dataTransfer).length > 0
}

/**
 * @param {Composer} owner
 * @param {File[]} files
 */
export function setImageFiles(owner, files) {
  if (!owner.imageInputTarget) return
  const dataTransfer = new DataTransfer()
  files.forEach((file) => dataTransfer.items.add(file))
  owner.imageInputTarget.files = dataTransfer.files
}

/** @param {Composer} owner */
export function currentImageFiles(owner) {
  if (!owner.imageInputTarget) return []
  return Array.from(owner.imageInputTarget.files || [])
}

/** @param {Composer} owner */
export function clearImageAttachments(owner) {
  owner.cachedImageFiles = null
  owner.setImageFiles([])
  owner.updateAttachmentList()
}

/**
 * @param {Composer} owner
 * @param {number} index
 */
export function removeImageAttachment(owner, index) {
  const files = owner.currentImageFiles().filter((_, fileIndex) => fileIndex !== index)
  owner.setImageFiles(files)
  owner.updateAttachmentList()
}

/** @param {Composer} owner */
export function updateAttachmentList(owner) {
  if (!owner.attachmentListTarget) return
  const files = owner.currentImageFiles()
  if (files.length) exitResend(owner)
  owner.attachmentListTarget.replaceChildren()
  if (!files.length) {
    owner.attachmentListTarget.style.display = 'none'
    return
  }

  owner.attachmentListTarget.style.display = ''
  files.forEach((file, index) => {
    const item = document.createElement('span')
    item.className = 'comment-attachment-item'
    item.textContent = file.name

    const removeButton = document.createElement('button')
    removeButton.type = 'button'
    removeButton.className = 'comment-attachment-remove'
    removeButton.setAttribute('aria-label', `Remove ${file.name}`)
    removeButton.textContent = '×'
    removeButton.addEventListener('click', () => owner.removeImageAttachment(index))

    item.appendChild(removeButton)
    owner.attachmentListTarget.appendChild(item)
  })
}
