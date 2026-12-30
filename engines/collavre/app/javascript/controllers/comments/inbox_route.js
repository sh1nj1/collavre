import csrfFetch from '../../lib/api/csrf_fetch'
import { collavreMountPath } from '../../lib/utils/creative_link_url'
import { selectCreatedTopic } from './topics/topic_creation_actions'
import { alertDialog } from '../../lib/utils/dialog'

const endpoint = () => collavreMountPath() + '/inbox_routes'

async function request(body, source) {
  const response = await csrfFetch(endpoint() + (source ? '/' + source : ''), {
    method: source ? 'PATCH' : 'POST',
    headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
    body: JSON.stringify(body)
  })
  if (!response.ok) throw new Error((await response.json().catch(() => ({}))).error || '')
  return response.json()
}

function node(tag, text) {
  const item = document.createElement(tag)
  item.textContent = text || ''
  return item
}

function button(label, action) {
  const item = node('button', label)
  item.type = 'button'
  item.onclick = action
  return item
}

function field(dialog, label, value, maxLength = 60) {
  const wrapper = node('label', label)
  const input = node(maxLength > 60 ? 'textarea' : 'input')
  input.value = value || ''
  input.maxLength = maxLength
  wrapper.append(input)
  dialog.append(wrapper)
  return input
}

function choose(chat, data, source) {
  const labels = chat.labelsValue
  const dialog = node('dialog')
  dialog.className = 'inbox-route'
  const heading = node('strong', source ? labels.finish : labels.choose)
  dialog.append(heading)
  const title = field(dialog, labels.title, data.title || data.title_fallback || labels.new_topic)
  let category, summary, mode
  if (source) {
    category = field(dialog, labels.category, data.category || labels.general, 24)
    mode = node('select')
    mode.append(new Option(labels.whole, 'whole'), new Option(labels.summary, 'summary'))
    mode.setAttribute('aria-label', labels.transfer)
    dialog.append(mode)
    summary = field(dialog, labels.summary, data.summary || data.summary_fallback, 1200)
    summary.parentElement.hidden = true
    mode.onchange = () => { summary.parentElement.hidden = mode.value !== 'summary' }
  }

  return new Promise(resolve => {
    function accept(row = {}) {
      const copying = row.creative_id && mode?.value === 'summary'
      if (copying && !summary.value.trim()) return summary.focus()
      if (row.creative_id && (source || row.audience)) {
        const warning = [copying ? labels.summary : source ? labels.whole : labels.send,
          row.creative, row.title || title.value, row.audience && labels.audience + ' · ' + row.audience]
        if (!window.confirm(warning.filter(Boolean).join('\n'))) return
      }
      dialog.close()
      resolve({ creative_id: row.creative_id, topic_id: row.topic_id, version: row.version,
        title: title.value.trim() || labels.new_topic, category: category?.value,
        revision: data.revision, summary: copying ? summary.value.trim() : undefined })
    }
    for (const row of data.matches || []) {
      const action = button(row.topic_id ? labels.continue : labels.new_topic, () => accept(row))
      action.append(node('strong', [row.creative, row.title && '# ' + row.title].filter(Boolean).join(' › ')))
      action.append(node('small', row.reason || row.excerpt))
      dialog.append(action)
    }
    dialog.append(button(source ? labels.store : labels.start, () => accept()),
      button(labels.cancel, () => dialog.close()))
    dialog.onclose = () => { dialog.remove(); resolve(null) }
    chat.element.append(dialog)
    chat.routeDialog = dialog
    dialog.showModal()
  })
}

export async function routeMessage(chat, tokens, text, restricted) {
  chat.hide()
  const labels = chat.labelsValue
  const data = restricted ? {} : await request({ message_text: text, search_tokens: tokens })
    .catch(() => ({ matches: [] }))
  if (!chat.ownInbox || chat.form.textareaTarget.value !== text) return
  data.title_fallback = restricted ? labels.new_topic : text.trim().slice(0, 48)
  if (data.casual && !data.matches.length) return { title: data.title || data.title_fallback || labels.new_topic }
  return choose(chat, data)
}

export function setRoute(body, route) {
  body.set('inbox_route', '1')
  body.delete('comment[topic_id]')
  if (route.topic_id) body.set('comment[topic_id]', route.topic_id)
  else body.set('inbox_title', route.title)
  if (route.version) body.set('inbox_version', route.version)
}

export function openRoute(form, route) {
  if (!route.topic_id) return
  if (route.creative_id && String(route.creative_id) !== String(form.creativeId)) {
    window.location.assign(collavreMountPath() + '/creatives/' + route.creative_id + '?topic_id=' + route.topic_id)
    return
  }
  const topics = form.application.getControllerForElementAndIdentifier(form.element, 'comments--topics')
  return selectCreatedTopic(topics, String(route.topic_id))
}

export async function finishConversation(chat) {
  if (chat.finishing || !chat.ownInbox) return
  chat.finishing = true
  const id = chat.form.currentTopicId
  try {
    const data = await request({ source_id: id })
    if (!chat.ownInbox || chat.form.currentTopicId !== id) return
    const choice = await choose(chat, data, id)
    if (!choice) return
    const destination = await request(choice, id)
    if (choice.creative_id) return openRoute(chat.form, destination)
    return openRoute(chat.form, { topic_id: chat.element.dataset.inboxMainId })
  } catch (error) {
    alertDialog(error.message || chat.labelsValue.conflict)
  } finally {
    chat.finishing = false
  }
}
