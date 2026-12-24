import { appendMentionAvatar } from './mention_avatar'
import CommonPopup from '../lib/common_popup'
import { caretAnchor } from '../utils/caret_position'
import { createClaim } from '../lib/claim_element'

function renderMention(user) {
  const item = document.createElement('div')
  item.className = 'mention-item'
  appendMentionAvatar(item, user)
  item.append(document.createTextNode(` ${user.name}`))
  return item.outerHTML
}

let mentionMenuInitialized = false
const claimTextarea = createClaim()

if (!mentionMenuInitialized) {
  mentionMenuInitialized = true

  document.addEventListener('turbo:load', function () {
    const textarea = document.querySelector('#new-comment-form textarea')
    const menu = document.getElementById('mention-menu')
    const popup = document.getElementById('comments-popup')
    if (!textarea || !menu || !claimTextarea(textarea)) return

    const list = menu.querySelector('.mention-results')
    let fetchTimer, requestId = 0

    const popupMenu = new CommonPopup(menu, {
      listElement: list,
      numberShortcuts: true,
      renderItem: renderMention,
      onSelect: (user) => {
        clearTimeout(fetchTimer)
        ++requestId
        insert(user)
        popupMenu.hide()
        textarea.focus()
      },
    })

    function insert(user) {
      const pos = textarea.selectionStart
      const before = textarea.value.slice(0, pos).replace(/@[^@\s]*$/, `@${user.name}: `)
      textarea.value = before + textarea.value.slice(pos)
      textarea.setSelectionRange(before.length, before.length)
    }

    function hide() {
      popupMenu.hide()
    }

    function show(users) {
      if (!users || users.length === 0) {
        hide()
        return
      }
      popupMenu.setItems(users)
      popupMenu.showAt(caretAnchor(textarea))
    }

    // Virtual keyboards may only supply the digit on beforeinput.
    textarea.addEventListener('beforeinput', (event) => {
      if (event.cancelable) popupMenu.handleNumberShortcut(event)
    })

    textarea.addEventListener('keydown', function (event) {
      if (popupMenu.handleKey(event)) return
    })

    function search(q, id) {
      const creativeId = popup?.dataset.creativeId
      const url = new URL('/users/search', window.location.origin)
      url.searchParams.set('q', q)
      if (creativeId) url.searchParams.set('creative_id', creativeId)
      fetch(url, { headers: { Accept: 'application/json' } })
        .then((r) => r.ok ? r.json() : [])
        .catch(() => [])
        .then((users) => {
          if (id === requestId && creativeId === popup?.dataset.creativeId) show(users)
        })
    }

    textarea.addEventListener('input', function () {
      clearTimeout(fetchTimer)
      const id = ++requestId
      const before = textarea.value.slice(0, textarea.selectionStart)
      const m = before.match(/@([^\s@]*)$/)
      if (!m) return hide()
      const q = m[1]
      if (q.length === 0) search(q, id)
      else fetchTimer = setTimeout(() => search(q, id), 200)
    })
  })
}
