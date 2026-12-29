/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'

const fakeTurbo = { StreamActions: {} }
jest.unstable_mockModule('@hotwired/turbo-rails', () => ({ Turbo: fakeTurbo }))
await import('../turbo_stream_actions')

const ROLLUP = '<div class="creative-row-end"><span class="creative-progress-incomplete">50%</span><button>Chat</button></div>'
const CONTROL = '<span data-progress-toggle="true" data-creative-id="5"><input type="checkbox" class="progress-toggle-checkbox"></span>'

let jobs = 0
function finishDelete(ancestors) {
  return fakeTurbo.StreamActions.creative_subtree_result.call({
    getAttribute: () => JSON.stringify({ id: 7, ids: [7], job_id: `job-${jobs += 1}`, ancestors }),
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

test.each([
  ['a stream result', ancestors => finishDelete(ancestors)],
  ['a delete that finished before its page loaded', ancestors => document.dispatchEvent(
    new CustomEvent('creative-subtree:completed', { detail: { id: 8, ids: [8], ancestors } }))],
])('%s refetches a filtered list instead of showing unfiltered progress', async (_name, complete) => {
  document.body.innerHTML = `
    <div id="creatives" data-creatives--tree-url-value="/creatives.json?tags[]=3">
      <creative-tree-row creative-id="5"></creative-tree-row>
    </div>`
  const row = document.querySelector('creative-tree-row')
  row.progressHtml = ROLLUP
  const refetch = jest.fn()
  document.addEventListener('creative-sync:refetch', refetch)

  await complete([{ id: 5, progress: 0, progress_html: CONTROL }])
  document.removeEventListener('creative-sync:refetch', refetch)

  expect(row.progressHtml).toBe(ROLLUP)
  expect(refetch).toHaveBeenCalledTimes(1)
})
