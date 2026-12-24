/**
 * @jest-environment jsdom
 */

import { jest } from '@jest/globals'

jest.unstable_mockModule('../creative_link_picker', () => ({
  openCreativeLinkPicker: jest.fn(),
}))

await import('../command_menu')

const flush = () => new Promise((resolve) => setTimeout(resolve, 0))
// flush() plus the placement frame CommonPopup defers its reveal to.
const settle = () => flush().then(() => new Promise((resolve) => requestAnimationFrame(() => setTimeout(resolve, 0))))

const COMMANDS = [
  { name: 'task_create', label: '/task_create', aliases: [] },
  { name: 'topic_list', label: '/topic_list', aliases: [] },
]

// The command list is fetched on every input event, so the menu's behaviour while
// a lookup is in flight is what the user actually sees when typing "/task".
describe('command menu typeahead', () => {
  const originalFetch = global.fetch

  const setup = () => {
    document.body.innerHTML = `
      <form id="new-comment-form"><textarea></textarea></form>
      <div id="comments-popup" data-creative-id="7"></div>
      <div id="command-menu" style="display:none">
        <ul data-popup-list></ul>
      </div>
    `
    document.dispatchEvent(new Event('turbo:load'))
    return {
      textarea: document.querySelector('textarea'),
      menu: document.getElementById('command-menu'),
    }
  }

  const type = (textarea, value) => {
    textarea.value = value
    textarea.setSelectionRange(value.length, value.length)
    textarea.dispatchEvent(new Event('input', { bubbles: true }))
  }

  afterEach(() => {
    document.body.innerHTML = ''
    global.fetch = originalFetch
    jest.clearAllMocks()
  })

  test('numbers only the first nine commands and renumbers after filtering', async () => {
    const commands = Array.from({ length: 11 }, (_, i) => ({ name: 'cmd' + i, label: '/cmd' + i }))
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: () => commands })
    const { textarea, menu } = setup()
    const press = (key, options = {}) => textarea.dispatchEvent(new KeyboardEvent('keydown', { key, cancelable: true, ...options }))
    type(textarea, '/')
    await settle()
    expect([...menu.querySelectorAll('kbd')].map(el => el.textContent).join('')).toBe('123456789')
    expect(menu.querySelectorAll('li')[9].querySelector('kbd')).toBeNull()
    for (const options of [{ ctrlKey: true }, { metaKey: true }, { altKey: true }, { shiftKey: true }, { isComposing: true }]) {
      expect(press('1', options)).toBe(true)
    }
    expect(press('0')).toBe(true)
    expect(press('9')).toBe(false)
    expect(textarea.value).toBe('/cmd8 ')
    type(textarea, '/cmd1')
    await settle()
    expect(menu.querySelectorAll('kbd')).toHaveLength(2)
    expect(press('3')).toBe(true)
    expect(press('2')).toBe(false)
    expect(textarea.value).toBe('/cmd10 ')
    expect(press('1')).toBe(true)
  })

  test('inserts a prompt immediately but preserves a fast multi-digit amount', async () => {
    const prompts = Array.from({ length: 10 }, (_, i) => ({ label: 'P' + i, body: 'Body ' + i }))
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: () => prompts })
    const { textarea, menu } = setup()
    const submit = jest.fn()
    textarea.form.addEventListener('submit', submit)
    type(textarea, '$')
    await settle()
    expect(menu.querySelectorAll('kbd')).toHaveLength(9)
    textarea.dispatchEvent(new KeyboardEvent('keydown', { key: '1', cancelable: true }))
    expect(textarea.value).toBe('Body 0')
    const next = new InputEvent('beforeinput', { inputType: 'insertText', data: '0', cancelable: true })
    if (textarea.dispatchEvent(next)) textarea.setRangeText('0', textarea.selectionStart, textarea.selectionEnd, 'end')
    expect(textarea.value).toBe('$10')
    expect(submit).not.toHaveBeenCalled()
  })

  test('a virtual keyboard selects a command from beforeinput alone', async () => {
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: () => COMMANDS })
    const { textarea } = setup()
    const beforeInput = (options) => textarea.dispatchEvent(new InputEvent('beforeinput', { cancelable: true, ...options }))
    type(textarea, '/')
    await settle()
    expect(beforeInput({ inputType: 'insertFromPaste', data: '2' })).toBe(true)
    expect(beforeInput({ inputType: 'insertText', data: '3' })).toBe(true)
    expect(beforeInput({ inputType: 'insertText', data: '2', cancelable: false })).toBe(true)
    expect(textarea.value).toBe('/')
    expect(beforeInput({ inputType: 'insertText', data: '2' })).toBe(false)
    expect(textarea.value).toBe('/topic_list ')
  })

  test.each([
    ['after the amount window', (_textarea, clock) => { clock.mockReturnValue(1300) }],
    ['after the caret moved', (textarea) => { textarea.setSelectionRange(0, 0) }],
    ['after another edit', (textarea) => { type(textarea, 'Body 0') }],
  ])('keeps the inserted prompt when a digit follows %s', async (_name, disturb) => {
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: () => [{ label: 'P0', body: 'Body 0' }] })
    const { textarea } = setup()
    type(textarea, '$')
    await settle()
    const clock = jest.spyOn(performance, 'now').mockReturnValue(1000)
    try {
      textarea.dispatchEvent(new KeyboardEvent('keydown', { key: '1', cancelable: true }))
      disturb(textarea, clock)
      textarea.dispatchEvent(new InputEvent('beforeinput', { inputType: 'insertText', data: '0', cancelable: true }))
      expect(textarea.value).toBe('Body 0')
    } finally {
      clock.mockRestore()
    }
  })

  test('navigation that keeps the chat open does not bind the menu again', async () => {
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: () => COMMANDS })
    const { textarea } = setup()
    document.dispatchEvent(new Event('turbo:load'))
    document.dispatchEvent(new Event('turbo:load'))
    type(textarea, '/')
    await settle()
    expect(global.fetch).toHaveBeenCalledTimes(1)
  })

  test('searches full prompts and inserts editable Markdown without submitting or losing the suffix', async () => {
    const body = 'Review **this**\n코드'
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: () => [
      { label: 'Other', body: 'Other' }, { label: '<Review>', body }
    ] })
    const { textarea, menu } = setup()
    const submit = jest.fn()
    textarea.form.addEventListener('submit', submit)
    type(textarea, '$')
    await settle()
    expect(menu.querySelectorAll('.common-popup-item')).toHaveLength(2)
    textarea.value = '$코드 suffix'
    textarea.setSelectionRange(3, 3)
    textarea.dispatchEvent(new Event('input'))
    await settle()
    expect(global.fetch).toHaveBeenCalledTimes(1)
    expect(global.fetch.mock.calls[0][0]).toBe('/creatives/7/contexts?prompts=1')
    expect(menu.textContent).toContain('<Review>')
    expect(menu.textContent).not.toContain('Other')
    const key = (key, isComposing = false) => textarea.dispatchEvent(new KeyboardEvent('keydown', { key, isComposing }))
    key('Enter', true)
    expect(textarea.value).toBe('$코드 suffix')
    key('ArrowDown')
    key('Enter')
    expect(textarea.value).toBe(body + ' suffix')
    expect(textarea.selectionStart).toBe(body.length)
    expect(submit).not.toHaveBeenCalled()
    expect(menu.style.display).toBe('none')
  })

  test('hides the prompt menu when the query stops matching and reopens it on backspace', async () => {
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: () => [
      { label: 'Review', body: '코드 리뷰' }
    ] })
    const { textarea, menu } = setup()

    type(textarea, '$코드')
    await settle()
    expect(menu.style.display).not.toBe('none')

    type(textarea, '$코드X')
    await settle()
    expect(menu.style.display).toBe('none')

    type(textarea, '$코드')
    await settle()
    expect(menu.style.display).not.toBe('none')
    expect(menu.textContent).toContain('Review')
    expect(global.fetch).toHaveBeenCalledTimes(1)
  })

  test('ignores inline dollars and drops a pending prompt lookup on escape or creative change', async () => {
    let resolve
    global.fetch = jest.fn(() => new Promise((done) => { resolve = done }))
    const { textarea, menu } = setup()
    type(textarea, 'Price $')
    expect(global.fetch).not.toHaveBeenCalled()
    for (const escape of [true, false]) {
      type(textarea, '$')
      if (escape) textarea.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }))
      else document.getElementById('comments-popup').dataset.creativeId = '8'
      resolve({ ok: true, json: () => [{ label: 'Old', body: 'Old' }] })
      await settle()
      expect(menu.style.display).toBe('none')
    }
  })

  test('shares one request across the keystrokes typed before it resolves', async () => {
    let resolveFetch
    global.fetch = jest.fn(() => new Promise((resolve) => { resolveFetch = resolve }))
    const { textarea, menu } = setup()

    for (const value of ['/', '/t', '/ta', '/tas', '/task']) type(textarea, value)
    expect(global.fetch).toHaveBeenCalledTimes(1)

    resolveFetch({ ok: true, json: () => Promise.resolve(COMMANDS) })
    await flush()

    expect(menu.style.display).toBe('block')
    // Only the query the user actually ended on is rendered.
    expect(menu.querySelectorAll('.common-popup-item')).toHaveLength(1)
    expect(menu.textContent).toContain('/task_create')
  })

  test('a failed lookup is not cached, so the next keystroke retries', async () => {
    global.fetch = jest.fn()
      .mockRejectedValueOnce(new Error('offline'))
      .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve(COMMANDS) })
    const { textarea, menu } = setup()

    type(textarea, '/')
    await flush()
    expect(menu.style.display).toBe('none')

    type(textarea, '/t')
    await flush()
    expect(global.fetch).toHaveBeenCalledTimes(2)
    expect(menu.style.display).toBe('block')
  })

  test('a lookup that lands after the "/" is deleted does not re-open the menu', async () => {
    let resolveFetch
    global.fetch = jest.fn(() => new Promise((resolve) => { resolveFetch = resolve }))
    const { textarea, menu } = setup()

    type(textarea, '/')
    // The user backspaces before the command list arrives.
    type(textarea, '')

    resolveFetch({ ok: true, json: () => Promise.resolve(COMMANDS) })
    await flush()

    expect(menu.style.display).toBe('none')
  })

  test('a stale lookup cannot overwrite the menu with an outdated query', async () => {
    const pending = []
    global.fetch = jest.fn(() => new Promise((resolve) => { pending.push(resolve) }))
    const { textarea, menu } = setup()

    type(textarea, '/')
    // Second keystroke reuses the in-flight request, so there is still only one.
    type(textarea, '/topic')
    expect(pending).toHaveLength(1)

    pending[0]({ ok: true, json: () => Promise.resolve(COMMANDS) })
    await flush()

    // Rendered for "/topic", not for the earlier empty query that would have
    // listed every command.
    expect(menu.querySelectorAll('.common-popup-item')).toHaveLength(1)
    expect(menu.textContent).toContain('/topic_list')
  })

  test('the popup is not blanked between keystrokes once it is open', async () => {
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: () => Promise.resolve(COMMANDS) })
    const { textarea, menu } = setup()

    type(textarea, '/')
    // Let the placement frame reveal the popup, as it does for a real first open.
    await settle()
    expect(menu.style.visibility).toBe('visible')

    // Every later keystroke must leave it on screen: blanking it here is what
    // made the menu blink once per character.
    for (const value of ['/t', '/ta', '/tas']) {
      type(textarea, value)
      await flush()
      expect(menu.style.visibility).toBe('visible')
    }
  })

  test('command arguments refocus after settlement without stealing deliberate focus', async () => {
    global.fetch = jest.fn().mockResolvedValue({
      ok: true,
      json: () => Promise.resolve([{
        name: 'task_create',
        label: '/task_create',
        aliases: [],
        input_schema: [{ name: 'title', type: 'string', required: false }],
      }]),
    })
    const { textarea, menu } = setup()
    const submit = document.createElement('button')
    const submitClick = jest.fn()
    let submissionId
    submit.type = 'button'
    submit.setAttribute('data-comments--form-target', 'submit')
    submit.addEventListener('click', (event) => {
      submitClick()
      submissionId = event.commandSubmissionId
      document.getElementById('comments-popup').dispatchEvent(
        new CustomEvent('comments--form:submit-started', { detail: { submissionId } }),
      )
    })
    document.getElementById('new-comment-form').appendChild(submit)

    type(textarea, '/task')
    await settle()
    textarea.dispatchEvent(new KeyboardEvent('keydown', {
      key: 'Enter',
      bubbles: true,
      cancelable: true,
    }))

    const titleInput = document.querySelector('#command-args-dialog textarea')
    titleInput.dispatchEvent(new KeyboardEvent('keydown', {
      key: 'Enter',
      bubbles: true,
      cancelable: true,
    }))
    await flush()

    expect(document.getElementById('command-args-dialog')).toBeNull()
    expect(menu.style.display).toBe('none')
    expect(submitClick).toHaveBeenCalledTimes(1)
    expect(document.activeElement).not.toBe(textarea)

    document.getElementById('comments-popup').dispatchEvent(
      new CustomEvent('comments--form:submit-settled', {
        detail: { submissionId: 'an-unrelated-send' },
      }),
    )
    expect(document.activeElement).not.toBe(textarea)

    document.getElementById('comments-popup').dispatchEvent(
      new CustomEvent('comments--form:submit-settled', { detail: { submissionId } }),
    )

    expect(document.activeElement).toBe(textarea)

    type(textarea, '/task')
    await settle()
    textarea.dispatchEvent(new KeyboardEvent('keydown', {
      key: 'Enter',
      bubbles: true,
      cancelable: true,
    }))
    document.querySelector('#command-args-dialog textarea').dispatchEvent(new KeyboardEvent('keydown', {
      key: 'Enter',
      bubbles: true,
      cancelable: true,
    }))
    await flush()

    const otherControl = document.createElement('button')
    document.body.appendChild(otherControl)
    otherControl.focus()
    document.getElementById('comments-popup').dispatchEvent(
      new CustomEvent('comments--form:submit-settled', { detail: { submissionId } }),
    )

    expect(submitClick).toHaveBeenCalledTimes(2)
    expect(document.activeElement).toBe(otherControl)
  })

  test('a rejected command submission removes its settlement listener', async () => {
    global.fetch = jest.fn().mockResolvedValue({
      ok: true,
      json: () => Promise.resolve([{
        name: 'task_create',
        label: '/task_create',
        aliases: [],
        input_schema: [{ name: 'title', type: 'string', required: false }],
      }]),
    })
    const { textarea } = setup()
    const submit = document.createElement('button')
    let rejectedSubmissionId
    submit.type = 'button'
    submit.setAttribute('data-comments--form-target', 'submit')
    submit.addEventListener('click', (event) => {
      rejectedSubmissionId = event.commandSubmissionId
      // No submit-started event: the form controller rejected this attempt.
    })
    document.getElementById('new-comment-form').appendChild(submit)

    type(textarea, '/task')
    await settle()
    textarea.dispatchEvent(new KeyboardEvent('keydown', {
      key: 'Enter', bubbles: true, cancelable: true,
    }))
    document.querySelector('#command-args-dialog textarea').dispatchEvent(new KeyboardEvent('keydown', {
      key: 'Enter', bubbles: true, cancelable: true,
    }))
    await flush()

    expect(document.activeElement).toBe(textarea)

    const otherControl = document.createElement('button')
    document.body.appendChild(otherControl)
    otherControl.focus()
    document.getElementById('comments-popup').dispatchEvent(
      new CustomEvent('comments--form:submit-settled', {
        detail: { submissionId: rejectedSubmissionId },
      }),
    )

    expect(document.activeElement).toBe(otherControl)
  })
})
