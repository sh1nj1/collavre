/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const alertDialog = jest.fn()
jest.unstable_mockModule('../../lib/utils/dialog', () => ({ alertDialog }))
const { initializeInviteLink } = await import('../../lib/share_modal_links')

describe('share modal invite link', () => {
  const refresh = jest.fn()
  const originalFetch = global.fetch
  let button

  beforeEach(() => {
    document.body.innerHTML = `
      <div id="share-creative-modal">
        <h2>Share</h2>
        <button id="creative-invite-link" data-creative-id="42"
          data-no-access-message="Denied" data-copied-template="Copied __PERMISSION__"></button>
        <select id="share-permission">
          <option value="write">Write</option>
          <option value="no_access">None</option>
        </select>
        <input id="share-user-email" value=" user@example.com ">
      </div>`
    button = document.querySelector('button')
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: async () => ({ url: '/invite/abc' }) })
    window.Plan42 = { copyTextToClipboard: jest.fn().mockResolvedValue() }
    initializeInviteLink(refresh)
  })

  afterEach(() => {
    global.fetch = originalFetch
    delete window.Plan42
    jest.restoreAllMocks()
    jest.clearAllMocks()
  })

  test('copies the selected permission link and refreshes invitations', async () => {
    button.click()
    await new Promise(resolve => setTimeout(resolve, 0))
    expect(fetch).toHaveBeenCalledWith('/invite', expect.objectContaining({
      method: 'POST',
      body: JSON.stringify({ creative_id: '42', permission: 'write', email: 'user@example.com' })
    }))
    expect(window.Plan42.copyTextToClipboard).toHaveBeenCalledWith('/invite/abc')
    expect(document.querySelector('.share-modal-message').textContent).toBe('Copied Write')
    expect(refresh).toHaveBeenCalledTimes(1)
  })

  test('blocks no_access invitations', () => {
    document.querySelector('select').value = 'no_access'
    button.click()
    expect(alertDialog).toHaveBeenCalledWith('Denied')
    expect(fetch).not.toHaveBeenCalled()
  })

  test('logs failures without refreshing or copying', async () => {
    const error = new Error('offline')
    const log = jest.spyOn(console, 'error').mockImplementation(() => {})
    fetch.mockRejectedValueOnce(error)
    button.click()
    await new Promise(resolve => setTimeout(resolve, 0))
    expect(log).toHaveBeenCalledWith('Failed to create invite link', error)
    expect(refresh).not.toHaveBeenCalled()
    expect(window.Plan42.copyTextToClipboard).not.toHaveBeenCalled()
  })

  test.each([
    ['a refusal', { ok: false, status: 403, json: async () => ({ error: 'forbidden' }) }],
    ['an answer without a link', { ok: true, json: async () => ({}) }],
  ])('%s shows the error and copies nothing', async (_label, response) => {
    jest.spyOn(console, 'error').mockImplementation(() => {})
    document.getElementById('share-creative-modal').dataset.errorMessage = 'Try again'
    fetch.mockResolvedValueOnce(response)
    button.click()
    await new Promise(resolve => setTimeout(resolve, 0))
    expect(document.querySelector('.share-modal-message-error').textContent).toBe('Try again')
    expect(window.Plan42.copyTextToClipboard).not.toHaveBeenCalled()
    expect(refresh).not.toHaveBeenCalled()
  })
})
