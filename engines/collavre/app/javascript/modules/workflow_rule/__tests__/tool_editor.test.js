/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { setHandlerType, toggleAgent } from '../rule_draft'

const fetch = jest.fn()
jest.unstable_mockModule('../../../lib/api/csrf_fetch', () => ({ default: fetch }))
const { ToolEditor, parseArguments } = await import('../tool_editor')

function setup() {
  document.body.innerHTML = `<fieldset data-run-options></fieldset><div id="editor">
    <input data-tool="name"><select data-tool="approver"></select>
    <textarea data-tool="question"></textarea><textarea data-tool="arguments"></textarea>
    <button data-variable="pr.title"></button>
    ${['form', 'yaml', 'fields', 'preview', 'sample', 'rule', 'error', 'save'].map(key =>
      `<button data-tool="${key}"></button>`).join('')}</div>`
  const draft = { on: 'github.mergeable', handler: { type: 'agent', agent_ids: [9] }, run: { mode: 'until_done' } }
  setHandlerType(draft, 'tool')
  toggleAgent(draft, 10, true)
  const panel = { root: document.body, role: () => document.querySelector('#editor'), draft,
    canManage: true, record: { id: 5, approvers: [[3, 'Dev']] }, url: String, save: jest.fn(),
    labels: { default_approver: 'Default', invalid_args: 'Invalid', invalid_preview: 'Bad Liquid' } }
  const editor = new ToolEditor(panel)
  expect(editor.render()).toBe(true)
  return { panel, editor, field: key => editor.field(key) }
}

afterEach(() => { jest.useRealTimers(); fetch.mockReset() })

test('form, cursor insertion, YAML, preview and save preserve agents and reject bad arguments', async () => {
  jest.useFakeTimers()
  const { panel, editor, field } = setup()
  expect(panel.draft.handler.agent_ids).toEqual([9, 10])
  expect(panel.draft.run).toBeUndefined()
  expect(field('save').disabled).toBe(true)
  field('question').value = 'PR ?'
  field('question').setSelectionRange(3, 3)
  field('approver').value = '3'
  document.querySelector('[data-variable]').click()
  expect(field('form').getAttribute('aria-pressed')).toBe('true')
  expect(field('form').disabled).toBe(false)
  field('yaml').click()
  expect(field('yaml').getAttribute('aria-pressed')).toBe('true')
  expect(field('form').getAttribute('aria-pressed')).toBe('false')
  field('arguments').value += '\n'
  field('yaml').click()
  expect(field('arguments').value.endsWith('\n\n')).toBe(true)
  expect(parseArguments(field('arguments').value)).toEqual({ question: 'PR {{ pr.title }}?', approver_user_id: 3 })
  field('arguments').value = 'question: ['
  editor.edit(field('arguments'))
  field('form').click()
  expect(field('error').textContent).toBe('Invalid')
  expect(field('save').disabled).toBe(true)
  field('arguments').value = 'question: "Merge {{ pr.number }}?"'
  editor.edit(field('arguments'))
  field('form').click()
  expect(field('question').value).toBe('Merge {{ pr.number }}?')
  expect(field('rule').textContent).toContain('approval_request')
  fetch.mockResolvedValue({ ok: true, json: async () => ({ preview: 'Merge 128?' }) })
  await jest.advanceTimersByTimeAsync(300)
  expect(field('sample').textContent).toBe('Merge 128?')
  panel.draft.topic_name = 'New topic'
  editor.render()
  expect(field('sample').textContent).toBe('Merge 128?')
  expect(field('rule').textContent).toContain('New topic')
  field('save').click()
  await jest.advanceTimersByTimeAsync(300)
  expect(fetch).toHaveBeenCalledTimes(1)
  expect(panel.save).toHaveBeenCalledTimes(1)
  fetch.mockResolvedValue({ ok: false, json: async () => ({}) })
  await editor.preview('{%')
  expect(field('error').textContent).toBe('Bad Liquid')
})

test.each(['[]', 'null', 'a: {}', 'a: 0.5', 'bad-key: false', 'a: &a [*a]'])('rejects %s', value => {
  expect(() => parseArguments(value)).toThrow()
})

test('custom tool names use YAML and renaming never discards invalid input', () => {
  const { field, editor, panel } = setup()
  const edit = (key, value) => {
    field(key).value = value
    editor.edit(field(key))
  }
  edit('name', 'bad name')
  expect(field('save').disabled).toBe(true)
  edit('name', 'pr_monitor')
  expect(field('arguments').hidden).toBe(false)
  edit('arguments', 'topic_id: 42')
  expect(panel.draft.handler.arguments).toEqual({ topic_id: 42 })
  expect(field('save').disabled).toBe(false)
  edit('arguments', 'topic_id: [')
  edit('name', 'approval_request')
  expect(field('arguments').value).toBe('topic_id: [')
  expect(field('save').disabled).toBe(true)
})

test('keeps a YAML-only approver until reverting to default and cancels preview on handler change', async () => {
  jest.useFakeTimers()
  const { panel, editor, field } = setup()
  field('yaml').click()
  field('arguments').value = 'question: Merge?\napprover_user_id: 42'
  editor.edit(field('arguments'))
  field('form').click()
  expect(field('approver').value).toBe('42')
  field('approver').value = ''
  field('approver').dispatchEvent(new Event('input', { bubbles: true }))
  expect(panel.draft.handler.arguments).toEqual({ question: 'Merge?' })
  setHandlerType(panel.draft, 'agent')
  expect(editor.render()).toBe(false)
  expect(editor.root.hidden).toBe(true)
  expect(jest.getTimerCount()).toBe(0)
  await jest.advanceTimersByTimeAsync(300)
  expect(fetch).not.toHaveBeenCalled()
})
