/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { Application } from '@hotwired/stimulus'
import ShareModalController from '../share_modal_controller'

const tick = () => new Promise(resolve => setTimeout(resolve, 0))
const originalFetch = global.fetch
let application

async function visit(id, { button = true, url = `/creatives/${id}?open_share=true&view=list#section` } = {}) {
  history.replaceState({ turbo: { restorationIdentifier: 'abc' } }, '', url)
  document.body.innerHTML = `
    <div data-controller="share-modal"></div>
    <div data-controller="share-modal" data-share-modal-auto-open-value="true">
      ${button ? `<button id="share-creative-btn" data-action="click->share-modal#open"
        data-share-modal-url-param="/creatives/${id}/creative_shares"></button>` : ''}
      <div data-share-modal-target="container"></div>
    </div>`
  await tick()
}

beforeEach(() => {
  global.fetch = jest.fn(async url => {
    const id = url.split('/')[2]
    return { ok: true, text: async () => `
      <div id="share-creative-modal" data-creative-id="${id}">
        <select class="share-modal-permission-select" data-update-url="/creatives/${id}/creative_shares/4">
          <option value="read">Read</option>
        </select>
      </div>` }
  })
  application = Application.start()
  application.register('share-modal', ShareModalController)
})

afterEach(async () => {
  document.body.replaceChildren()
  await tick()
  application.stop()
  document.body.classList.remove('no-scroll')
  document.documentElement.removeAttribute('data-turbo-preview')
  history.replaceState(null, '', '/')
  global.fetch = originalFetch
})

test('successive visits open the destination once and edit only its grant', async () => {
  await visit(3)
  expect(document.querySelector('#share-creative-modal').dataset.creativeId).toBe('3')
  document.dispatchEvent(new Event('turbo:before-cache'))
  expect(document.querySelector('#share-creative-modal')).toBeNull()
  expect(document.body.classList.contains('no-scroll')).toBe(false)

  await visit(2)
  expect(fetch).toHaveBeenCalledTimes(2)
  expect(document.querySelector('#share-creative-modal').dataset.creativeId).toBe('2')
  expect(location.search + location.hash).toBe('?view=list#section')
  expect(history.state.turbo.restorationIdentifier).toBe('abc')
  document.querySelector('select').dispatchEvent(new Event('change'))
  expect(fetch).toHaveBeenLastCalledWith('/creatives/2/creative_shares/4', expect.objectContaining({ method: 'PATCH' }))

  await visit(2, { url: location.href })
  expect(fetch).toHaveBeenCalledTimes(3)
  expect(document.querySelector('#share-creative-modal')).toBeNull()
})

test('consumes the flag without opening when the button is absent or access is denied', async () => {
  await visit(2, { button: false })
  expect(fetch).not.toHaveBeenCalled()
  expect(location.search).toBe('?view=list')
  fetch.mockResolvedValueOnce({ ok: false, status: 403 })
  const opened = jest.fn()
  document.addEventListener('share-modal:opened', opened)
  await visit(1)
  document.removeEventListener('share-modal:opened', opened)
  expect(fetch).toHaveBeenCalledTimes(1)
  expect(opened).not.toHaveBeenCalled()
  expect(document.body.classList.contains('no-scroll')).toBe(false)
})

test('a cached preview leaves the flag for the fresh page', async () => {
  document.documentElement.setAttribute('data-turbo-preview', '')
  await visit(2)
  expect(fetch).not.toHaveBeenCalled()
  expect(location.search).toContain('open_share=true')
  document.documentElement.removeAttribute('data-turbo-preview')
  await visit(2, { url: location.href })
  expect(fetch).toHaveBeenCalledTimes(1)
})
