import { healthStateFor, healthStateForUserId } from '../../comments/user_menu'

// The only answers that are evidence the reader lost access to the creative.
// Everything else a failed fetch can report — offline, a 500, a proxy's error
// page — is evidence about the network, not about the participant list.
const ACCESS_DENIED_STATUSES = [401, 403, 404]

export function loadParticipants(owner, creativeId = owner.creativeId, { preserveMenus = false } = {}) {
  if (!creativeId) return
  const loadVersion = ++owner._participantLoadVersion
  return fetch(`/creatives/${creativeId}/comments/participants`, {
    cache: 'no-store',
    headers: { Accept: 'application/json' },
  })
    .then(async (response) => {
      if (!response.ok) {
        const payload = await response.json().catch(() => ({}))
        const error = new Error(payload.error || owner.element.dataset.noPermissionText || 'No permission')
        error.status = response.status
        throw error
      }
      return response.json()
    })
    .then((data) => {
      if (!owner._isCurrentParticipantLoad(loadVersion, creativeId)) return
      owner.participantsData = data.users
      owner.participantRefresh.scheduleDeadline(data.users, () => {
        owner.renderParticipants(owner.currentPresentIds, { preserveMenus: true })
        owner.dispatchPresenceChanged(owner.currentPresentIds)
      })
      owner.canShare = data.can_share
      owner.formController?.setCommentPermission(data.can_comment)
      owner.renderParticipants(owner.currentPresentIds, { preserveMenus })
      // Agent liveness arrives with the participant list, not over the presence
      // stream, so the avatars rendered on each message need to be told.
      owner.dispatchPresenceChanged(owner.currentPresentIds)
      owner.renderTypingIndicator()
    })
    .catch((error) => {
      if (!owner._isCurrentParticipantLoad(loadVersion, creativeId)) return
      // A background refresh nobody asked for must not destroy what is on
      // screen. A dropped connection or a 500 says nothing about who the
      // participants are, so the last good snapshot stays and the open profile
      // menu with it; only an answer that refuses the read clears the strip.
      const accessDenied = ACCESS_DENIED_STATUSES.includes(error?.status)
      if (preserveMenus && !accessDenied) return
      if (accessDenied) {
        owner.handleAccessRevoked()
        return
      }
      owner.participantsData = []
      owner.canShare = false
      owner.renderParticipants([])
      owner.renderTypingIndicator()
    })
}

// Chat presence and agent liveness answer different questions and must stay
// separate: `presentIds` is who has this creative open, and it alone drives
// read receipts. An agent is online when its gateway says it can run, whether
// or not anyone is watching.
export function participantHealthState(owner, user, presentIds) { return healthStateFor(user, presentIds, owner.participantUserMenuLabels) }

// The same answer by id, for the avatars rendered on each message: an agent in
// the message list and the same agent in the participant strip must not
// disagree about whether it is online or why its health is unknown.
export function userHealthState(owner, userId, presentIds = owner.currentPresentIds) {
  return healthStateForUserId(owner.participantsData, userId, presentIds, owner.participantUserMenuLabels)
}

export function _isCurrentParticipantLoad(owner, loadVersion, creativeId) {
  return loadVersion === owner._participantLoadVersion && String(creativeId) === String(owner.creativeId)
}
