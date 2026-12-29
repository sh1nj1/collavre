/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'

const fakeTurbo = { StreamActions: {} }
jest.unstable_mockModule('@hotwired/turbo-rails', () => ({ Turbo: fakeTurbo }))
await import('../turbo_stream_actions')

const ROLLUP = '<div class="creative-row-end"><span class="creative-progress-incomplete">50%</span><button>Chat</button></div>'
const CONTROL = '<span data-progress-toggle="true" data-creative-id="5"><input type="checkbox" class="progress-toggle-checkbox"></span>'

function finishDelete(ancestors) {
  return fakeTurbo.StreamActions.creative_subtree_result.call({
    getAttribute: () => JSON.stringify({ id: 7, ids: [7], job_id: 'linked', ancestors }),
  })
}

function toggledId(row) {
  const template = document.createElement('template')
  template.innerHTML = row.progressHtml
  return template.content.querySelector('[data-progress-toggle]')?.dataset.creativeId
}

test('a finished delete updates every displayed link of an ancestor, each toggle naming its own row', async () => {
  document.body.innerHTML = `
    <creative-tree-row is-title creative-id="50" data-origin-id="5"></creative-tree-row>
    <creative-tree-row creative-id="51" data-origin-id="5"></creative-tree-row>
    <creative-tree-row creative-id="5"></creative-tree-row>
    <creative-tree-row creative-id="60" data-origin-id="6"></creative-tree-row>`
  const rows = [...document.querySelectorAll('creative-tree-row')]
  rows.forEach(row => { row.progressHtml = ROLLUP })

  await finishDelete([{ id: 5, progress: 0, progress_html: CONTROL }])

  expect(rows.map(toggledId)).toEqual(['50', '51', '5', undefined])
  expect(rows.map(row => row.dataset.progressValue)).toEqual(['0', '0', '0', undefined])
  expect(rows[0].progressHtml).toContain('<button>Chat</button>')
  expect(rows[3].progressHtml).toBe(ROLLUP)
})
