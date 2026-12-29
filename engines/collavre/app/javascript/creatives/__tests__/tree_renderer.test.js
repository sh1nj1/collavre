/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'

import {
  applyRowProperties,
  renderCreativeTree,
  dispatchCreativeTreeUpdated,
  replaceProgressControl,
  syncProgressHtmlFromDom,
  updateProgressHtml,
} from '../tree_renderer'

const TOGGLE_HTML = '<span class="progress-toggle-wrap" data-progress-toggle="true" data-current-progress="0" data-new-progress="1" data-mark-complete="Mark complete" data-mark-incomplete="Mark incomplete" title="Mark complete"><input type="checkbox" class="progress-toggle-checkbox" aria-label="Mark complete"></span>'

test('only full renders mark their tree update as a full replacement', () => {
  const tree = document.createElement('div')
  const updates = []
  tree.addEventListener('creative-tree:updated', event => updates.push(event.detail))
  dispatchCreativeTreeUpdated(tree, { fullRender: true })
  dispatchCreativeTreeUpdated(tree)
  expect(updates).toEqual([{ fullRender: true }, null])
})

test('updates checkbox markup and the next action for binary progress broadcasts', () => {
  const complete = updateProgressHtml(TOGGLE_HTML, 1, '100%')
  expect(complete).toContain('checked="checked"')
  expect(complete).toContain('data-current-progress="1"')
  expect(complete).toContain('data-new-progress="0"')
  expect(complete).toContain('title="Mark incomplete"')
  expect(complete).toContain('aria-label="Mark incomplete"')

  const incomplete = updateProgressHtml(complete, 0, '0%')
  expect(incomplete).not.toContain('checked="checked"')
  expect(incomplete).toContain('data-current-progress="0"')
  expect(incomplete).toContain('data-new-progress="1"')
  expect(incomplete).toContain('title="Mark complete"')
  expect(incomplete).toContain('aria-label="Mark complete"')
})

test('keeps percentage markup working for non-interactive progress', () => {
  const html = '<span class="creative-progress-incomplete">0%</span>'

  expect(updateProgressHtml(html, 0.5, '50%')).toBe('<span class="creative-progress-incomplete">50%</span>')
  expect(updateProgressHtml(html, 1, '✓')).toBe('<span class="creative-progress-complete">✓</span>')
})

test('replaces only the progress control while preserving row-end content', () => {
  const html = '<div class="creative-row-end">' + TOGGLE_HTML + '<button class="comments-btn">Comments</button></div>'
  const rollup = '<span class="creative-progress-incomplete">50%</span>'

  const result = replaceProgressControl(html, rollup)

  expect(result).toContain(rollup)
  expect(result).not.toContain('progress-toggle-checkbox')
  expect(result).toContain('comments-btn')
})

test('keeps a broadcast progress template instead of restoring stale DOM markup', () => {
  const row = document.createElement('creative-tree-row')
  row.progressHtml = '<span class="creative-progress-incomplete">0%</span>'
  row.dataset.progressHtml = row.progressHtml
  row.innerHTML = '<span class="creative-progress-area"><span class="creative-progress-incomplete">0%</span></span>'
  row.requestUpdate = jest.fn()

  applyRowProperties(row, {
    templates: { progress_html: TOGGLE_HTML },
  })

  expect(row.progressHtml).toBe(TOGGLE_HTML)
  expect(row.dataset.progressHtml).toBe(TOGGLE_HTML)
  expect(row.requestUpdate).toHaveBeenCalledTimes(1)
})

test('preserves dirty cron state while reconciling a full progress template', () => {
	const currentProgressHtml = `
		${TOGGLE_HTML}
		<span data-cron-key="cron-42">
			<textarea data-cron-badge-target="messageInput"
				data-cron-saved-message="Saved message">Saved message</textarea>
			<button data-action="click->cron-badge#saveMessage">Save</button>
			<button data-action="click->cron-badge#destroy">Delete</button>
		</span>
		<span class="comments-btn">1</span>
	`
	const serverProgressHtml = `
		<span class="creative-progress-incomplete">50%</span>
		<span data-cron-key="cron-42">
			<textarea data-cron-badge-target="messageInput"
				data-cron-saved-message="Server message">Server message</textarea>
			<button data-action="click->cron-badge#saveMessage">Save</button>
			<button data-action="click->cron-badge#destroy">Delete</button>
		</span>
		<span class="comments-btn">2</span>
	`
	const row = document.createElement('creative-tree-row')
	row.progressHtml = currentProgressHtml
	row.dataset.progressHtml = currentProgressHtml
	row.innerHTML = `<span class="creative-progress-area">${currentProgressHtml}</span>`
	row.requestUpdate = jest.fn()
	const currentTask = row.querySelector('[data-cron-key="cron-42"]')
	currentTask.querySelector('textarea').value = '\nDraft message'
	currentTask.dataset.cronSaveOperation = '6'
	currentTask.dataset.cronDeleteOperation = '7'
	currentTask.querySelector('[data-action~="click->cron-badge#saveMessage"]').disabled = true
	currentTask.querySelector('[data-action~="click->cron-badge#destroy"]').disabled = true

	applyRowProperties(row, { templates: { progress_html: serverProgressHtml } })

	const template = document.createElement('template')
	template.innerHTML = row.progressHtml
	const nextTask = template.content.querySelector('[data-cron-key="cron-42"]')
	expect(template.content.querySelector('.creative-progress-incomplete').textContent).toBe('50%')
	expect(template.content.querySelector('.comments-btn').textContent).toBe('2')
	expect(nextTask.querySelector('textarea').value).toBe('\nDraft message')
	expect(nextTask.dataset.cronSaveOperation).toBe('6')
	expect(nextTask.dataset.cronDeleteOperation).toBe('7')
	expect(nextTask.querySelector('[data-action~="click->cron-badge#saveMessage"]').disabled).toBe(true)
	expect(nextTask.querySelector('[data-action~="click->cron-badge#destroy"]').disabled).toBe(true)
})

test('replaces the progress control when a remote update changes binary eligibility', () => {
  const row = document.createElement('creative-tree-row')
  row.progressHtml = TOGGLE_HTML
  row.dataset.progressHtml = row.progressHtml
  row.requestUpdate = jest.fn()
  const partial = '<span class="creative-progress-incomplete">50%</span>'

  applyRowProperties(row, {
    inline_editor_payload: { progress: 0.5 },
    progress_control_html: partial,
  })

  expect(row.progressHtml).toBe(partial)

  applyRowProperties(row, {
    inline_editor_payload: { progress: 0 },
    progress_control_html: TOGGLE_HTML,
  })

  expect(row.progressHtml).toBe(TOGGLE_HTML)
})

test('preserves a dirty cron message when an incremental progress update rerenders the row', () => {
  const progressHtml = `
    <span data-cron-key="cron-42">
      <textarea data-cron-badge-target="messageInput"
                data-cron-saved-message="Saved message">Saved message</textarea>
    </span>
    ${TOGGLE_HTML}
  `
  const row = document.createElement('creative-tree-row')
  row.progressHtml = progressHtml
  row.dataset.progressHtml = progressHtml
  row.innerHTML = `<span class="creative-progress-area">${progressHtml}</span>`
  row.requestUpdate = jest.fn()
  row.querySelector('textarea').value = '\nHalf-typed message'

  applyRowProperties(row, {
    inline_editor_payload: { progress: 0.5 },
    progress_control_html: '<span class="creative-progress-incomplete">50%</span>',
  })

  const template = document.createElement('template')
  template.innerHTML = row.progressHtml
  const input = template.content.querySelector('textarea')
  expect(input.value).toBe('\nHalf-typed message')
  expect(input.dataset.cronSavedMessage).toBe('Saved message')
})

test('keeps in-flight cron controls disabled during DOM synchronization', () => {
  const progressHtml = `
    <span data-cron-badge-target="task" data-cron-key="cron-42">
      <textarea data-cron-badge-target="messageInput"
                data-cron-saved-message="Saved message">Saved message</textarea>
      <button data-action="click->cron-badge#saveMessage">Save</button>
    </span>
    ${TOGGLE_HTML}
  `
  const row = document.createElement('creative-tree-row')
  row.progressHtml = progressHtml
  row.dataset.progressHtml = progressHtml
  row.innerHTML = `<span class="creative-progress-area">${progressHtml}</span>`
  const input = row.querySelector('textarea')
  const button = row.querySelector('button[data-action]')
  input.value = 'Half-typed message'
  input.disabled = true
  button.disabled = true

  syncProgressHtmlFromDom(row)

  const template = document.createElement('template')
  template.innerHTML = row.progressHtml
  expect(template.content.querySelector('textarea').value).toBe('Half-typed message')
  expect(template.content.querySelector('textarea').disabled).toBe(true)
  expect(template.content.querySelector('button').disabled).toBe(true)
})

test('rendered rows carry the server type into the inline editor cache', () => {
  const row = document.createElement('creative-tree-row')
  applyRowProperties(row, { inline_editor_payload: { creative_type: 'workflow' } })
  expect(row.dataset.creativeType).toBe('workflow')
  applyRowProperties(row, { inline_editor_payload: { creative_type: '' } })
  expect(row.dataset.creativeType).toBe('')
})

test.each([true, false])('a pending subtree stays hidden during parent rendering (replace=%s)', replace => {
  const tree = document.createElement('div')
  tree.dataset.pendingSubtreeId = '42'
  renderCreativeTree(tree, [{ id: 42, children_container: { id: 'creative-children-42' } }], { replace })
  expect(tree.children).toHaveLength(0)
})

test('inline pending deletions survive a fresh render until the worker rejects them', async () => {
  const { acknowledgeDelete, finishDelete } = await import('../../lib/subtree_deletion')
  const tree = document.createElement('div')
  const nodes = [{ id: 56, dom_id: 'creative-56' }]
  acknowledgeDelete(56, 'inline')
  renderCreativeTree(tree, nodes)
  expect(tree.children).toHaveLength(0)
  finishDelete({ id: 56, ids: [], job_id: 'inline' })
  renderCreativeTree(tree, nodes)
  expect(tree.querySelector('creative-tree-row')).toBeTruthy()
})

test('a tree read before a subtree delete finished does not bring its creatives back', async () => {
  const { acknowledgeDelete, finishDelete } = await import('../../lib/subtree_deletion')
  const tree = document.createElement('div')
  acknowledgeDelete(57, 'completed')
  finishDelete({ id: 57, ids: [57, 58], job_id: 'completed' })
  renderCreativeTree(tree, [57, 58, 59].map(id => ({ id, dom_id: `creative-${id}` })))
  expect([...tree.querySelectorAll('creative-tree-row')].map(row => row.getAttribute('creative-id'))).toEqual(['59'])
})

test('a render reuses rows it can identify and drops elements without an id', () => {
  const tree = document.createElement('div')
  const nodes = [{ id: 61, dom_id: 'creative-61', children_container: { id: 'creative-children-61' } }]
  renderCreativeTree(tree, nodes)
  const [row, children] = tree.children
  tree.insertAdjacentHTML('beforeend', '<creative-tree-row></creative-tree-row><div class="creative-children"></div>')

  renderCreativeTree(tree, nodes, { replace: false })

  expect([...tree.children]).toEqual([row, children])
})
