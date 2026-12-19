/** @jest-environment jsdom */
import { getCreativeDropLabel } from '../creative_label'

afterEach(() => document.body.replaceChildren())

test('the current tree label wins over stale drag data and is returned as text', () => {
  const row = document.createElement('creative-tree-row')
  row.setAttribute('creative-id', '9')
  row.dataset.descriptionHtml = '<b>Saved</b>'
  row.descriptionHtml = ' <em>Current &amp; updated</em> '
  document.body.append(row)
  const data = { creativeLabels: { 9: 'Earlier' } }
  expect(getCreativeDropLabel(9, data)).toBe('Current & updated')
  delete row.descriptionHtml
  expect(getCreativeDropLabel('9', data)).toBe('Saved')
})

test('an empty row falls back to the workspace original label or visible text', () => {
  document.body.innerHTML = `
    <creative-tree-row creative-id="9"></creative-tree-row>
    <div class="creative-workspace-tree-row" data-creative-id="9">
      <a class="creative-workspace-tree-link" data-original-label=" Original "> Translated </a>
    </div>`
  expect(getCreativeDropLabel(9, {})).toBe('Original')
  delete document.querySelector('a').dataset.originalLabel
  expect(getCreativeDropLabel(9, {})).toBe('Translated')
})

test('a drop outside the source tree uses a carried label or the id', () => {
  expect(getCreativeDropLabel(9, { creativeLabels: { 9: 'From another window' } })).toBe('From another window')
  expect(getCreativeDropLabel(9, {})).toBe('9')
})
