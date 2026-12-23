import { setSubmitMode } from '../submit_button_mode'

describe('setSubmitMode', () => {
  let button

  beforeEach(() => {
    button = document.createElement('button')
    button.dataset.sendLabel = '메시지 보내기'
    button.innerHTML = '<svg class="send-icon"></svg>'
  })

  it('labels the button for a mode without touching its content', () => {
    setSubmitMode(button, 'send-review', 'Send review')

    expect(button.dataset.submitMode).toBe('send-review')
    expect(button.getAttribute('aria-label')).toBe('Send review')
    expect(button.getAttribute('title')).toBe('Send review')
    expect(button.querySelector('svg.send-icon')).not.toBeNull()
  })

  it('restores the localized send label when the mode is empty', () => {
    setSubmitMode(button, 'edit', 'Update comment')
    setSubmitMode(button, null)

    expect(button.dataset.submitMode).toBeUndefined()
    expect(button.getAttribute('aria-label')).toBe('메시지 보내기')
    expect(button.hasAttribute('title')).toBe(false)
    expect(button.querySelector('svg.send-icon')).not.toBeNull()
  })
})
