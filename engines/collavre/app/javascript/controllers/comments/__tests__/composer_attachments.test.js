/** @jest-environment jsdom */
import FormController from '../form_controller'
import { jest } from '@jest/globals'
import { handlePaste, extractImageFiles, handleDrop } from '../composer_attachments'

const image = new File(['image'], 'photo.png', { type: 'image/png' })
const text = new File(['note'], 'note.txt', { type: 'text/plain' })

test('prefers image files and uses transfer items only as a fallback', () => {
  const fallback = new File(['image'], 'photo.jpg', { type: 'image/jpeg' })
  const items = [
    { kind: 'string' },
    { kind: 'file', getAsFile: () => null },
    { kind: 'file', getAsFile: () => text },
    { kind: 'file', getAsFile: () => fallback }
  ]
  expect(extractImageFiles(null)).toEqual([])
  expect(extractImageFiles({ files: [text] })).toEqual([])
  expect(extractImageFiles({ files: [text, image], items })).toEqual([image])
  expect(extractImageFiles({ files: [text], items })).toEqual([fallback])
})

test('a second picker selection preserves earlier attachments even if the input resets', () => {
  const owner = {
    currentImageFiles: () => [image],
    imageInputTarget: { click: jest.fn(), files: [] },
    setImageFiles: jest.fn(),
    updateAttachmentList: jest.fn()
  }
  const event = { preventDefault: jest.fn() }
  FormController.prototype.handleImageButtonClick.call(owner, event)
  expect(event.preventDefault).toHaveBeenCalled()
  expect(owner.imageInputTarget.click).toHaveBeenCalled()
  FormController.prototype.handleImageChange.call(owner)
  expect(owner.setImageFiles).toHaveBeenCalledWith([image])
  expect(owner.cachedImageFiles).toBeNull()
  expect(owner.updateAttachmentList).toHaveBeenCalledTimes(1)
})

test('only image drops consume the event and append to existing files', () => {
  const owner = {
    currentImageFiles: () => [text], extractImageFiles,
    setImageFiles: jest.fn(), updateAttachmentList: jest.fn()
  }
  const event = { preventDefault: jest.fn(), dataTransfer: { files: [text] } }
  handleDrop(owner, event)
  expect(event.preventDefault).not.toHaveBeenCalled()
  expect(owner.setImageFiles).not.toHaveBeenCalled()
  event.dataTransfer.files = [image]
  handleDrop(owner, event)
  expect(event.preventDefault).toHaveBeenCalledTimes(1)
  expect(owner.setImageFiles).toHaveBeenCalledWith([text, image])
  expect(owner.updateAttachmentList).toHaveBeenCalledTimes(1)
})

test('HTML paste replaces just the selection, moves the caret and emits input', () => {
  const textareaTarget = document.createElement('textarea')
  const input = jest.fn()
  textareaTarget.addEventListener('input', input)
  textareaTarget.value = 'aXb'
  textareaTarget.setSelectionRange(1, 2)
  const event = { preventDefault: jest.fn(), clipboardData: { getData: () => '<div>hello</div>' } }
  handlePaste({ textareaTarget }, event)
  expect(textareaTarget.value).toBe('a\n```html\n<div>hello</div>\n```b')
  expect(textareaTarget.selectionStart).toBe(textareaTarget.value.length - 1)
  expect(input).toHaveBeenCalledTimes(1)
  expect(event.preventDefault).toHaveBeenCalledTimes(1)
})

test('remove buttons keep their attachment index and hide an empty list', () => {
  let files = [image, text]
  const list = document.createElement('div')
  const host = {
    currentImageFiles: () => files,
    setImageFiles: updated => { files = updated },
    attachmentListTarget: list,
    removeImageAttachment: FormController.prototype.removeImageAttachment,
    updateAttachmentList: FormController.prototype.updateAttachmentList,
  }
  host.updateAttachmentList()
  list.querySelectorAll('button')[1].click()
  expect(files).toEqual([image])
  expect(list.querySelector('button').getAttribute('aria-label')).toContain(image.name)
  list.querySelector('button').click()
  expect(list.style.display).toBe('none')
})
