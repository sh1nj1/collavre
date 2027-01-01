// Pure edits on a workflow rule payload (`data.workflow_rule`). The panel reads
// form controls into these helpers so the payload logic stays testable.

const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value)

export function copyRule(rule) {
  return isObject(rule) ? JSON.parse(JSON.stringify(rule)) : {}
}
export const ruleArray = value => (Array.isArray(value) ? value : [])

const autoAgent = () => ({ type: 'agent', agent_ids: [] })
const toolHandler = handler => ({
  type: 'tool',
  name: typeof handler.name === 'string' ? handler.name : '',
  arguments: isObject(handler.arguments) ? handler.arguments : {}
})

// block and ask may carry a reason; context requires content and nothing else.
function decisionHandler(type, handler) {
  if (type === 'drop') return { type }
  if (type === 'context') return { type, content: typeof handler.content === 'string' ? handler.content : '' }
  return typeof handler.reason === 'string' ? { type, reason: handler.reason } : { type }
}

// Hook events act around an agent turn instead of routing to a responder:
// post_response runs a tool after a reply; pre_routing decides whether and how
// a turn is handed to its agent. Each allows only its own handler types.
export const HOOK_HANDLERS = { github_pr_checked: ['emit'], post_response: ['tool'], pre_routing: ['context', 'ask', 'block', 'drop'] }
export const HOOK_EVENTS = Object.keys(HOOK_HANDLERS)
export const ROUTED_HANDLERS = ['agent', 'human', 'none', 'tool']
export const DECISION_HANDLERS = HOOK_HANDLERS.pre_routing
export const handlerTypesFor = event => HOOK_HANDLERS[event] || ROUTED_HANDLERS
// Events whose rules can narrow to the linked item (or its direct children).
export const SCOPED_EVENTS = ['child_added', 'creative_completed', 'pre_routing']
// Events that carry no comment, so conditions on the comment never match them.
export const COMMENTLESS_EVENTS = ['github_pr_checked', 'user_added', 'child_added', 'creative_completed']
export const PR_URL_PATTERN = 'https://github\\.com/[\\w.-]+/[\\w.-]+/pull/\\d+'
// Common credential shapes: OpenAI/Anthropic-style keys, GitHub tokens, AWS
// access key ids and PEM private keys.
export const SECRET_PATTERN =
  '(?:sk-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{36,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----)'
// Options that only shape a routed execution; hook rules drop them.
const ROUTING_OPTIONS = ['emits', 'topic_name', 'topic_seed', 'topic_source', 'run']

// Starting points offered when a creative becomes a rule.
export function templateRule(key, labels = {}) {
  if (key === 'child_added') {
    return {
      on: 'child_added', handler: autoAgent(), when: { scope: 'direct' },
      topic_name: labels.template_topic_name, topic_seed: 'branch_main',
      run: { mode: 'until_done', max: 10, cooldown: 30 }
    }
  }
  if (key === 'codex_review') {
    return {
      on: 'github_pr_checked', handler: { type: 'emit' },
      emits: 'github.mergeable', transition: 'false_to_true', transition_key: '{{ pr.head }}',
      when: { liquid: `{% assign bot = "chatgpt-codex-connector[bot]" %}
{% assign body = pr.last_comment.body | downcase | replace: "’", "'" %}
{% if pr.likes contains bot %}
  true
{% elsif pr.last_comment.author == bot %}
  {% if body contains "didn't find any issues" or body contains "didn't find any major issues" %}
    true
  {% endif %}
{% endif %}` }
    }
  }
  if (key === 'pr_monitor') {
    return {
      on: 'post_response',
      handler: toolHandler({ name: 'pr_monitor', arguments: { topic_id: '{{ topic.id }}', pr_url: '{{ match }}' } }),
      when: { body_pattern: PR_URL_PATTERN }
    }
  }
  if (key === 'secret_guard') {
    return {
      on: 'pre_routing',
      handler: decisionHandler('block', { reason: labels.template_block_reason }),
      when: { body_pattern: SECRET_PATTERN }
    }
  }
  if (key === 'turn_context') {
    return { on: 'pre_routing', handler: decisionHandler('context', { content: labels.template_context_content }) }
  }
  if (key === 'comment') return { on: 'comment_created', handler: autoAgent(), when: { body_contains: ['/pull/'] } }
  return { on: 'comment_created', handler: autoAgent() }
}

// Sets `key` or `group.key`; undefined deletes, and an emptied group is dropped.
export function setPath(rule, path, value) {
  const [key, child] = path.split('.')
  if (!child) {
    if (value === undefined) delete rule[key]
    else rule[key] = value
    return rule
  }
  const group = isObject(rule[key]) ? rule[key] : {}
  if (value === undefined) delete group[child]
  else group[child] = value
  if (Object.keys(group).length) rule[key] = group
  else delete rule[key]
  return rule
}

// Auto (empty agent_ids) and specific agents exclude each other.
export function toggleAgent(rule, id, checked) {
  const handler = isObject(rule.handler) ? rule.handler : {}
  const current = ruleArray(handler.agent_ids)
  let ids = []
  if (id !== null) ids = checked ? [...new Set([...current, id])] : current.filter(value => value !== id)
  if (handler.type === 'tool') handler.agent_ids = ids
  else rule.handler = { ...handler, type: 'agent', agent_ids: ids }
  return rule
}

export function setHandlerType(rule, type) {
  const handler = isObject(rule.handler) ? rule.handler : {}
  if (type === 'agent') rule.handler = { type, agent_ids: ruleArray(handler.agent_ids) }
  else if (type === 'tool') {
    rule.handler = toolHandler(handler)
    if (rule.on && !HOOK_EVENTS.includes(rule.on)) {
      rule.handler.agent_ids = ruleArray(handler.agent_ids)
      rule.handler.name ||= 'approval_request'
      delete rule.run
    }
  }
  else if (DECISION_HANDLERS.includes(type)) rule.handler = decisionHandler(type, handler)
  else rule.handler = { type }
  return rule
}

// Conditions on the comment, dropped for COMMENTLESS_EVENTS.
export const COMMENT_CONDITIONS = ['when.author_agent', 'when.body_contains', 'when.body_pattern']

// Scope only applies to scoped events; other events drop it, and commentless
// events drop the comment conditions.
// Moving to a hook event drops routing options and switches to the event's
// first handler type unless the current one is allowed (pre_routing starts as
// context, which saves nothing until its content is written, so picking the
// event never blocks or pauses turns by itself); leaving a hook event switches
// back to Auto and drops judge.
export function setEvent(rule, event) {
  const wasHook = HOOK_EVENTS.includes(rule.on)
  if (rule.on === 'github_pr_checked') {
    delete rule.emits
    delete rule.transition
    delete rule.transition_key
  }
  if (rule.on !== event) setPath(rule, 'when.source', undefined)
  rule.on = event
  const dropped = SCOPED_EVENTS.includes(event) ? [] : ['when.scope']
  if (COMMENTLESS_EVENTS.includes(event)) dropped.push(...COMMENT_CONDITIONS)
  dropped.forEach(path => setPath(rule, path, undefined))
  if (HOOK_EVENTS.includes(event)) {
    ROUTING_OPTIONS.forEach(key => setPath(rule, key, undefined))
    if (event === 'github_pr_checked') {
      setPath(rule, 'when.judge', undefined)
      rule.emits = 'github.mergeable'
      rule.transition = 'false_to_true'
    }
    if (!wasHook && rule.handler?.type === 'tool') rule.handler = toolHandler({})
    const allowed = HOOK_HANDLERS[event]
    const current = isObject(rule.handler) ? rule.handler.type : undefined
    if (!allowed.includes(current)) setHandlerType(rule, allowed[0])
  } else if (wasHook) {
    setPath(rule, 'when.judge', undefined)
    rule.handler = autoAgent()
  }
  return rule
}

// Where a routed rule runs: Main, the topic its event came from, or a named
// topic. A stored name (even blank) means named, so the choice survives until
// a name is typed.
export function topicTarget(rule) {
  if (rule.topic_source === 'event') return 'event'
  return typeof rule.topic_name === 'string' ? 'named' : 'main'
}

// Only a named topic takes a name and a seed.
export function setTopicTarget(rule, target) {
  setPath(rule, 'topic_source', target === 'event' ? 'event' : undefined)
  if (target !== 'named') ['topic_name', 'topic_seed'].forEach(key => setPath(rule, key, undefined))
  else if (typeof rule.topic_name !== 'string') rule.topic_name = ''
  return rule
}

const blankToUndefined = value => (value.trim() === '' ? undefined : value)
const integerOrUndefined = value => (value.trim() === '' ? undefined : Number(value))
// Throws SyntaxError on invalid JSON or a non-object; the panel reports it.
const jsonObject = value => {
  if (value.trim() === '') return undefined
  const parsed = JSON.parse(value)
  if (!isObject(parsed)) throw new SyntaxError('Expected a JSON object')
  return parsed
}
const lines = value => {
  const phrases = value.split('\n').map(line => line.trim()).filter(Boolean)
  return phrases.length ? [...new Set(phrases)] : undefined
}

const VALUE_READERS = {
  emits: value => value.trim(),
  transition_key: blankToUndefined,
  'when.scope': value => value,
  'when.author_agent': value => ({ yes: true, no: false })[value],
  'when.body_contains': lines,
  'when.liquid': blankToUndefined,
  'when.body_pattern': blankToUndefined,
  'when.judge': jsonObject,
  'handler.name': value => value.trim(),
  'handler.arguments': value => jsonObject(value) || {},
  'handler.reason': blankToUndefined,
  // Required for context: an emptied field stays '' so the server reports it.
  'handler.content': value => value,
  topic_name: value => blankToUndefined(value) && value.trim(),
  'run.max': integerOrUndefined,
  'run.cooldown': integerOrUndefined
}

const SETTERS = {
  on: (rule, event) => setEvent(rule, event === 'custom' ? 'github.mergeable' : event),
  custom_event: (rule, value) => { rule.on = value.trim() },
  transition: (rule, checked) => {
    setPath(rule, 'transition', checked ? 'false_to_true' : undefined)
    if (!checked) delete rule.transition_key
  },
  'handler.type': setHandlerType,
  'handler.action': setHandlerType,
  topic_target: setTopicTarget,
  topic_seed: (rule, checked) => setPath(rule, 'topic_seed', checked ? 'branch_main' : undefined),
  'run.until_done': (rule, checked) => setPath(rule, 'run.mode', checked ? 'until_done' : undefined)
}

// Applies one control's value; returns false for fields it does not own.
export function applyField(rule, field, value) {
  const setter = SETTERS[field]
  const reader = VALUE_READERS[field]
  if (setter) setter(rule, value)
  else if (reader) setPath(rule, field, reader(value))
  return Boolean(setter || reader)
}

export function setSources(rule, sources) {
  return setPath(rule, 'when.source', sources.length ? sources : undefined)
}
