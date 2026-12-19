import { safeHtml } from '../../lib/html_escape.js'
import { entityListPopup, closeEntityListPopup, toggleEntityListPopup } from '../../lib/entity_list_popup'
import { elementAnchor } from '../../lib/common_popup'
import { createUserMenu } from '../../comments/user_menu'
import { buildTypingEntry } from './typing_entry'

const PARTICIPANT_LIST_MODAL_ID = 'participant-list-modal'

export function renderParticipants(owner, presentIds, { preserveMenus = false } = {}) {
  if (!owner.hasParticipantsTarget || !owner.participantsData) {
    if (owner.hasParticipantsTarget) owner.participantsTarget.replaceChildren()
    owner.updateParticipantActionButtons(presentIds)
    return
  }
  if (preserveMenus && owner.updateRenderedParticipantPresence(presentIds)) {
    owner.updateParticipantActionButtons(presentIds)
    owner.updateReadReceiptPresence(presentIds)
    return
  }
  owner.participantsTarget.replaceChildren()
  owner.participantsData.forEach((user) => {
    const state = owner.participantHealthState(user, presentIds)
    const wrapper = createUserMenu({
      user,
      online: state.online,
      healthStatus: state.kind,
      statusText: state.label,
      labels: owner.participantUserMenuLabels,
      menuId: `participant-user-menu-${user.id}`,
      draggable: Boolean(user.ai_user)
    })

    owner.participantsTarget.appendChild(wrapper)
  })

  owner.updateParticipantActionButtons(presentIds)
  owner.updateReadReceiptPresence(presentIds)
}

export function updateRenderedParticipantPresence(owner, presentIds) {
  const menus = Array.from(owner.participantsTarget.querySelectorAll('.comment-user-menu'))
  const usersById = new Map(owner.participantsData.map(user => [String(user.id), user]))
  const orderedUsers = menus.map(menu => usersById.get(menu.dataset.commentUserMenuUserIdValue))
  if (menus.length !== owner.participantsData.length || orderedUsers.includes(undefined)) return false

  owner.participantsData = orderedUsers
  menus.forEach((menu, index) => {
    const state = owner.participantHealthState(orderedUsers[index], presentIds)
    menu.querySelector('.comment-presence-avatar')?.classList.toggle('inactive', !state.online)
    const status = menu.querySelector('.comment-user-popup-status')
    const statusLabel = menu.querySelector('[data-comment-user-menu-target="statusLabel"]')
    if (status && statusLabel) {
      status.classList.remove('is-online', 'is-offline', 'is-unknown', 'is-check_error')
      status.classList.add(`is-${state.kind}`)
      statusLabel.textContent = state.label
    }
  })
  return true
}

// The add and list buttons are pinned outside the horizontally scrolling avatar
// strip, so they stay reachable however many participants there are.
export function updateParticipantActionButtons(owner, presentIds = owner.currentPresentIds) {
  if (owner.hasAddParticipantButtonTarget) {
    const canOpenShare = Boolean(owner.canShare && owner.creativeId)
    owner.addParticipantButtonTarget.style.display = canOpenShare ? '' : 'none'
    if (canOpenShare) {
      owner.addParticipantButtonTarget.dataset.shareModalUrlParam = `/creatives/${owner.creativeId}/creative_shares`
    } else {
      delete owner.addParticipantButtonTarget.dataset.shareModalUrlParam
    }
  }
  if (owner.hasParticipantListButtonTarget) {
    const hasParticipants = (owner.participantsData || []).length > 0
    owner.participantListButtonTarget.style.display = hasParticipants ? '' : 'none'
  }
  owner.refreshOpenParticipantListPopup(presentIds)
}

export function prepareParticipantListToggle(owner, event) {
  owner.participantListToggleGuard.prepare(event, Boolean(owner._participantListPopup()?.popup?.isOpen()))
}

export function finishParticipantListToggle(owner, event) {
  owner.participantListToggleGuard.finish(event)
}

export function cancelParticipantListToggle(owner, event = {}) {
  owner.participantListToggleGuard.cancel(event)
}

export function _participantListPopup(owner) {
  return entityListPopup(owner, PARTICIPANT_LIST_MODAL_ID)
}

export function _closeParticipantListPopup(owner) {
  closeEntityListPopup(owner, PARTICIPANT_LIST_MODAL_ID)
  owner._participantListToggleGuard?.cancel()
  owner.setParticipantListButtonExpanded(false)
}

export function openParticipantListPopup(owner, event) {
  if (owner.participantListToggleGuard.consume()) return

  const anchor = elementAnchor(event.currentTarget)

  const openWith = (popup) => {
    popup.openForItems(
      owner.participantListItems(),
      anchor,
      (item) => owner.selectParticipantListItem(item),
      owner.element
    )
    owner.setParticipantListButtonExpanded(true)
  }

  toggleEntityListPopup({
    owner: owner,
    id: PARTICIPANT_LIST_MODAL_ID,
    placeholder: owner.element.dataset.participantSearchPlaceholderText || 'Search users...',
    open: openWith,
    setExpanded: (expanded) => owner.setParticipantListButtonExpanded(expanded)
  })
}

export function participantListItems(owner, presentIds = owner.currentPresentIds) {
  const present = presentIds || []
  return (owner.participantsData || []).map((user) => {
    // Offline reads the same here as it does on the avatar strip.
    const state = owner.participantHealthState(user, present)
    return {
      id: user.id,
      label: user.name,
      avatarUrl: user.avatar_url,
      iconKey: user.avatar_url ? null : 'user',
      muted: !state.online,
      statusLabel: state.label
    }
  })
}

// Selecting from the searchable list opens the same profile menu as the avatar strip.
export function selectParticipantListItem(owner, item) {
  const menu = Array.from(owner.participantsTarget.querySelectorAll('[data-comment-user-menu-user-id-value]'))
    .find((element) => element.dataset.commentUserMenuUserIdValue === String(item.id))
  if (!menu) return

  const popupMenu = owner.application.getControllerForElementAndIdentifier(menu, 'popup-menu')
  // Let the list-item click finish bubbling before popup-menu installs its
  // document click listener; otherwise that same click immediately hides it.
  requestAnimationFrame(() => popupMenu?.show())
}

export function refreshOpenParticipantListPopup(owner, presentIds = owner.currentPresentIds) {
  const modal = owner.element.querySelector(`#${PARTICIPANT_LIST_MODAL_ID}`)
  const popup = modal && owner.application.getControllerForElementAndIdentifier(modal, 'entity-list')
  if (popup?.popup?.isOpen()) popup.updateItems(owner.participantListItems(presentIds))
}

export function handleParticipantListClose(owner, event) {
  if (event.target?.id !== PARTICIPANT_LIST_MODAL_ID) return
  owner.setParticipantListButtonExpanded(false)
}

export function setParticipantListButtonExpanded(owner, expanded) {
  if (owner.hasParticipantListButtonTarget) {
    owner.participantListButtonTarget.setAttribute('aria-expanded', String(expanded))
  }
}

export function renderTypingIndicator(owner, { newItem = false, force = false } = {}) {
  if (!owner.hasTypingIndicatorTarget) return

  // Capture stick-to-end BEFORE mutating the DOM: only auto-scroll a newly
  // added item into view when the user was already parked at the right edge,
  // so we never yank them away from a chip they scrolled back to look at.
  // `force` overrides that guard for cases where the scroll is always wanted
  // (e.g. the local user's own typing indicator first appearing).
  const stickToEnd = force || (newItem && owner.isScrollRowAtEnd())

  owner.typingIndicatorTarget.replaceChildren()

  const ids = Object.keys(owner.typingUsers)
  if (ids.length === 0) {
    owner.typingIndicatorTarget.style.opacity = '0'
    owner.typingIndicatorTarget.style.pointerEvents = 'auto'
    return
  }

  owner.typingIndicatorTarget.style.opacity = '1'

  // Add stop button first (before avatars/names) for active agent tasks
  const hasActiveTask = ids.some((id) => owner.activeAgentTasks[id]?.length > 0)
  if (hasActiveTask) {
    const stopBtn = document.createElement('button')
    stopBtn.type = 'button'
    stopBtn.className = 'agent-stop-btn'
    stopBtn.title = owner.typingIndicatorTarget.dataset.stopAgentText || 'Stop'
    stopBtn.innerHTML = safeHtml`<span class="agent-stop-icon">\u25A0</span> ${stopBtn.title}`
    stopBtn.addEventListener('click', () => {
      ids.forEach((id) => {
        const tasks = owner.activeAgentTasks[id]
        if (tasks?.length > 0) {
          // Cancel the last (most recent) task
          owner.cancelAgentTask(tasks[tasks.length - 1], id)
        }
      })
    })
    owner.typingIndicatorTarget.appendChild(stopBtn)
  }

  ids.forEach((id) => owner.typingIndicatorTarget.appendChild(owner.typingEntry(id)))

  if (stickToEnd) owner.scrollRowToEnd()
}

export function typingEntry(owner, id) {
  return buildTypingEntry({
    name: owner.typingUsers[id],
    user: owner.participantsData?.find((participant) => String(participant.id) === id),
    isAgent: !!owner.agentStates[id] || owner.activeAgentTasks[id]?.length > 0,
    agentState: owner.agentStates[id],
    labels: owner.typingIndicatorTarget.dataset,
  })
}
