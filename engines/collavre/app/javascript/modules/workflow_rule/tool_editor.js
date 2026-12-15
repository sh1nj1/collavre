import yaml from 'js-yaml'
import csrfFetch from '../../lib/api/csrf_fetch'
import { HOOK_EVENTS } from './rule_draft'

export function parseArguments(value) {
  const args = yaml.load(value, { schema: yaml.JSON_SCHEMA })
  if (!args || typeof args !== 'object' || Array.isArray(args)) throw new TypeError()
  for (const [key, arg] of Object.entries(args)) {
    if (!/^[a-z][a-z0-9_]{0,63}$/.test(key)) throw new TypeError()
    if (!['boolean', 'string'].includes(typeof arg) && !Number.isSafeInteger(arg)) throw new TypeError()
  }
  return args
}

function validApproval(args) {
  if (Object.keys(args).some(key => !['question', 'approver_user_id'].includes(key))) return false
  if (typeof args.question !== 'string' || !args.question.trim()) return false
  const id = args.approver_user_id
  return id === undefined || (Number.isSafeInteger(id) && id > 0) || (typeof id === 'string' && !!id.trim())
}

export class ToolEditor {
  constructor(panel) {
    this.panel = panel
    this.root = panel.role('routed-tool')
    this.root?.addEventListener('input', event => this.edit(event.target))
    this.root?.addEventListener('click', event => this.click(event.target))
  }

  field(key) { return this.root.querySelector(`[data-tool="${key}"]`) }
  get approval() { return this.handler.name === 'approval_request' }

  render() {
    if (!this.root) return false
    const { draft, record } = this.panel
    const active = draft.handler?.type === 'tool' && !HOOK_EVENTS.includes(draft.on)
    this.root.hidden = !active
    if (!active) {
      this.reset()
      return false
    }
    this.panel.root.querySelector('[data-run-options]').hidden = true
    if (this.handler !== draft.handler) {
      this.handler = draft.handler
      this.handler.arguments ||= {}
      this.populate(record)
      this.mode(!this.approval)
      this.sync()
    }
    this.validate()
    return true
  }

  reset() {
    clearTimeout(this.timer)
    this.request?.abort()
    this.sample = null
    this.handler = null
  }

  populate(record) {
    this.field('name').value = this.handler.name
    const options = new Map(record.approvers || [])
    const id = this.handler.arguments.approver_user_id
    if (id && !options.has(id)) options.set(id, String(id))
    this.field('approver').replaceChildren(new Option(this.panel.labels.default_approver, ''),
      ...[...options].map(([value, label]) => new Option(label, value)))
  }

  sync() {
    const args = this.handler.arguments
    this.invalid = false
    this.field('arguments').value = yaml.dump(args)
    this.field('question').value = args.question || ''
    const approver = this.field('approver')
    approver.value = args.approver_user_id || ''
    if (args.approver_user_id && !approver.value) {
      approver.add(new Option(args.approver_user_id, args.approver_user_id, false, true))
    }
  }

  mode(raw) {
    this.raw = raw
    this.field('fields').hidden = raw
    this.field('arguments').hidden = !raw
    this.field('preview').hidden = !this.approval
    this.field('form').disabled = !this.approval
    this.field('form').setAttribute('aria-pressed', String(!raw))
    this.field('yaml').setAttribute('aria-pressed', String(raw))
  }

  click(target) {
    if (!this.panel.canManage) return
    const key = target.dataset.tool
    if (key === 'save' && !target.disabled) return this.panel.save()
    if (key === 'form' || key === 'yaml') {
      if (this.invalid || this.raw === (key === 'yaml')) return
      this.mode(key === 'yaml')
      this.sync()
    }
    if (!target.dataset.variable) return
    const input = this.field(this.raw ? 'arguments' : 'question')
    input.setRangeText(`{{ ${target.dataset.variable} }}`, input.selectionStart, input.selectionEnd, 'end')
    input.focus()
    this.edit(input)
  }

  edit(input) {
    if (!this.panel.canManage) return
    this.panel.status?.('')
    const key = input.dataset.tool
    if (key === 'name') {
      this.handler.name = input.value.trim()
      this.mode(!this.approval || this.invalid)
      if (!this.invalid) this.sync()
    } else if (this.raw) {
      try {
        this.handler.arguments = parseArguments(input.value)
        this.invalid = false
      } catch { this.invalid = true }
    } else {
      const args = this.handler.arguments
      args.question = this.field('question').value
      const id = this.field('approver').value
      if (id) args.approver_user_id = /^\d+$/.test(id) ? Number(id) : id
      else delete args.approver_user_id
    }
    this.validate()
  }

  invalidDraft() {
    return this.invalid || !/^[a-z][a-z0-9_]{0,63}$/.test(this.handler.name) || (this.approval && !validApproval(this.handler.arguments))
  }

  validate() {
    clearTimeout(this.timer)
    this.request?.abort()
    const { question } = this.handler.arguments
    const bad = this.invalidDraft()
    this.field('rule').textContent = bad ? '' : yaml.dump(this.panel.draft)
    this.field('error').textContent = bad ? this.panel.labels.invalid_args : ''
    const cached = this.approval && !bad && this.sample?.question === question
    this.field('sample').textContent = cached ? this.sample.text : ''
    this.field('save').disabled = bad || (this.approval && !cached)
    if (!bad && this.approval && !cached) this.timer = setTimeout(() => this.preview(question), 250)
  }

  async preview(question) {
    const request = this.request = new AbortController()
    const { record, labels } = this.panel
    if (!this.panel.canManage || this.handler !== this.panel.draft.handler) return
    try {
      const response = await csrfFetch(this.panel.url(record.id ?? this.panel.id), {
        method: 'PATCH', headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
        signal: request.signal, body: JSON.stringify({ preview_question: question })
      })
      const result = await response.json()
      if (request.signal.aborted) return
      if (!response.ok) throw new Error()
      this.sample = { question, text: result.preview }
      this.field('sample').textContent = result.preview
      this.field('save').disabled = false
    } catch {
      if (!request.signal.aborted) this.field('error').textContent = labels.invalid_preview
    }
  }
}
