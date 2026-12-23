/** @jest-environment jsdom */
import '../creatives'
import '../creative_row_swipe'

const load = () => document.dispatchEvent(new Event('turbo:load'))

// Turbo caches a clone: attributes are kept, listeners are not.
function restoreFromCache() {
  document.body.replaceChildren(...Array.from(document.body.childNodes, node => node.cloneNode(true)))
  load()
}

test('the edit toggle works once per click, also after Back to a cached page', () => {
  document.body.innerHTML = '<button id="toggle-edit-btn"></button><div class="creative-row"></div>'
  const shown = () => document.querySelector('.creative-row').classList.contains('show-edit')
  load()
  load()
  document.getElementById('toggle-edit-btn').click()
  expect(shown()).toBe(true)
  restoreFromCache()
  document.getElementById('toggle-edit-btn').click()
  expect(shown()).toBe(false)
})

test('apply tags works after Back to a cached page', () => {
  document.body.innerHTML = '<button id="apply-tags"></button><input type="checkbox" class="tag-checkbox" value="3" checked>'
  let reads = 0
  const query = document.querySelectorAll
  load()
  restoreFromCache()
  load()
  // The click ends in a navigation jsdom cannot follow, so count the reads of the tags.
  document.querySelectorAll = function (selector) {
    if (selector === '.tag-checkbox:checked') { reads += 1; throw new Error('stop before navigating') }
    return query.call(this, selector)
  }
  const swallow = event => event.preventDefault()
  window.addEventListener('error', swallow)
  document.getElementById('apply-tags').click()
  window.removeEventListener('error', swallow)
  delete document.querySelectorAll
  expect(reads).toBe(1)
})
