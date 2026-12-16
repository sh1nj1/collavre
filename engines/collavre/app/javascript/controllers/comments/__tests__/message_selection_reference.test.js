import { jest } from '@jest/globals'
import { checkboxesInTextSelection, finishTextSelection, setMessageSelection, startsTextSelection } from '../message_selection'

// A sub-topic's chat (topic 9) leading with its referenced parent message
// (topic 3), whose checkbox came back with a live update of that message.
function renderChat({ openTopicId = '9' } = {}) {
  const item = (id, topicId) => `
    <div class="comment-item" data-topic-id="${topicId}">
      <div class="comment-select"><input type="checkbox" class="comment-select-checkbox" value="${id}"></div>
      <div class="comment-content">message ${id}</div>
    </div>`
  document.body.innerHTML = `<div id="comments-list" data-current-topic-id="${openTopicId}">${item(1, '3')}${item(2, '9')}${item(4, '')}</div>`
  return document.getElementById('comments-list')
}

const checkbox = (list, id) => list.querySelector(`.comment-select-checkbox[value="${id}"]`)

describe('referenced parent message in a sub-topic', () => {
  it('cannot be selected, and loses its checkbox when tried', () => {
    const list = renderChat()
    const selection = new Set()
    const reference = checkbox(list, 1)
    reference.checked = true

    setMessageSelection(reference, selection)

    expect(selection.size).toBe(0)
    expect(checkbox(list, 1)).toBeNull()
    expect(list.querySelector('.selected-for-move')).toBeNull()
  })

  it('leaves the sub-topic\'s own and topic-less messages selectable', () => {
    const list = renderChat()
    const selection = new Set()

    for (const id of [2, 4]) {
      checkbox(list, id).checked = true
      setMessageSelection(checkbox(list, id), selection)
    }

    expect([...selection]).toEqual(['2', '4'])
  })

  it('selects every message when no topic is open', () => {
    const list = renderChat({ openTopicId: '' })
    const selection = new Set()
    checkbox(list, 1).checked = true

    setMessageSelection(checkbox(list, 1), selection)

    expect([...selection]).toEqual(['1'])
  })

  it('is skipped by a text selection that runs across it', () => {
    const list = renderChat()
    const range = document.createRange()
    range.selectNodeContents(list)
    const textSelection = { rangeCount: 1, isCollapsed: false, toString: () => 'message', getRangeAt: () => range }

    const picked = checkboxesInTextSelection(list, textSelection)

    expect(picked.map(({ value }) => value)).toEqual(['2', '4'])
  })
})

describe('text selection across messages', () => {
  const press = (target, overrides = {}) => ({ button: 0, detail: 1, target, ...overrides })

  it('starts with a plain left press on message text', () => {
    const list = renderChat()
    const text = list.querySelector('.comment-content')
    const editable = document.createElement('div')
    editable.setAttribute('contenteditable', 'true')
    list.appendChild(editable)

    expect(startsTextSelection(list, press(text))).toBe(true)
    expect(startsTextSelection(list, press(text, { button: 2 }))).toBe(false)
    expect(startsTextSelection(list, press(text, { detail: 2 }))).toBe(false)
    expect(startsTextSelection(list, press(document.body))).toBe(false)
    expect(startsTextSelection(list, press(text.firstChild))).toBe(false)
    expect(startsTextSelection(list, press(editable))).toBe(false)
  })

  it('selects the messages a finished text selection ran across', () => {
    const list = renderChat()
    const range = document.createRange()
    range.selectNodeContents(list)
    jest.spyOn(window, 'getSelection').mockReturnValue(
      { rangeCount: 1, isCollapsed: false, toString: () => 'message', getRangeAt: () => range }
    )
    const controller = { listTarget: list, textSelectionStarted: true, selectCheckboxes: jest.fn() }

    finishTextSelection(controller, { button: 2 })
    expect(controller.textSelectionStarted).toBe(true)

    finishTextSelection(controller, { button: 0 })
    expect(controller.textSelectionStarted).toBe(false)
    expect(controller.selectCheckboxes.mock.calls[0][0].map(({ value }) => value)).toEqual(['2', '4'])

    finishTextSelection(controller, { button: 0 })
    expect(controller.selectCheckboxes).toHaveBeenCalledTimes(1)
  })

  it('selects nothing when the selection covers no message', () => {
    const list = renderChat()
    jest.spyOn(window, 'getSelection').mockReturnValue({ rangeCount: 0, isCollapsed: true, toString: () => '' })
    const controller = { listTarget: list, textSelectionStarted: true, selectCheckboxes: jest.fn() }

    finishTextSelection(controller, { button: 0 })

    expect(controller.selectCheckboxes).not.toHaveBeenCalled()
  })
})
