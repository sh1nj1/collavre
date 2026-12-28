/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'

const csrfFetch = jest.fn()
const alertDialog = jest.fn()
const confirmDialog = jest.fn()
jest.unstable_mockModule('../../../lib/api/csrf_fetch', () => ({ default: csrfFetch }))
jest.unstable_mockModule('../../../lib/utils/dialog', () => ({ alertDialog, confirmDialog }))
jest.unstable_mockModule('../../../lib/api/response_error', () => ({
  responseError: async (response, fallback) => response.message ?? fallback,
}))

const { deleteNotices, noticeSelection } = await import('../notice_selection')

describe('notice selection', () => {
  let pane
  let button

  beforeEach(() => {
    csrfFetch.mockReset().mockResolvedValue({ ok: true })
    alertDialog.mockReset()
    confirmDialog.mockReset().mockResolvedValue(true)
    document.body.innerHTML = `<div id="list"><button data-attention-action="delete"><span></span></button>
      <div class="inbox-notice"><input class="comment-select-checkbox" type="checkbox" value="12" checked></div>
      <input class="other" type="checkbox"></div>`
    const listTarget = document.getElementById('list')
    button = listTarget.querySelector('button')
    pane = { listTarget, element: document.body, inboxIdValue: '7', failedTextValue: 'Failed.', isOpen: true, load: jest.fn() }
  })

  test.each([
    ['the server message', { ok: false, message: 'Not allowed' }, 'Not allowed'],
    ['the fallback', { ok: false, message: '' }, 'Failed.'],
  ])('a failed deletion reports %s and reloads the list', async (_name, response, message) => {
    csrfFetch.mockResolvedValue(response)
    await deleteNotices(pane, button)
    expect(alertDialog).toHaveBeenCalledWith(message)
    expect(button.disabled).toBe(false)
    expect(pane.load).toHaveBeenCalledTimes(1)
  })

  test('nothing is deleted when the list was replaced during confirmation', async () => {
    confirmDialog.mockImplementation(async () => { button.remove(); return true })
    await deleteNotices(pane, button)
    expect(csrfFetch).not.toHaveBeenCalled()
  })

  test('a list closed during deletion is not reloaded', async () => {
    csrfFetch.mockImplementation(async () => { pane.isOpen = false; return { ok: true } })
    await deleteNotices(pane, button)
    expect(pane.load).not.toHaveBeenCalled()
  })

  test('other checkboxes leave the delete button alone', () => {
    button.hidden = true
    noticeSelection(pane, { target: pane.listTarget.querySelector('.other') })
    expect(button.hidden).toBe(true)
  })
})
