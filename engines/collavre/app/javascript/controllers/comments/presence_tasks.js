import csrfFetch from '../../lib/api/csrf_fetch'

const AGENT_TASK_POLL_INTERVAL = 15000 // Poll active task statuses every 15s

export function cancelAllAgentTasks(owner) {
  const agentIds = Object.keys(owner.activeAgentTasks)
  if (agentIds.length === 0) return false
  agentIds.forEach((agentId) => {
    const tasks = owner.activeAgentTasks[agentId]
    if (tasks?.length > 0) {
      owner.cancelAgentTask(tasks[tasks.length - 1], agentId)
    }
  })
  return true
}

export function cancelAgentTask(owner, taskId, agentId) {
  csrfFetch(`/tasks/${taskId}/cancel`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
  })
    .then((response) => {
      if (response.ok) {
        owner.dropAgentTask(agentId, taskId)
        owner.maybeStopAgentTaskPoll()
        owner.syncGlobalAgentTasks()
        owner.renderTypingIndicator()
      }
    })
    .catch((err) => console.warn('[presence] cancel agent task failed:', err))
}

const chipRequests = new WeakMap()

export function clearChannelChips(owner) {
  chipRequests.delete(owner)
  const target = owner.hasChannelChipsTarget ? owner.channelChipsTarget : null
  if (!target) return
  target.replaceChildren()
  delete target.dataset.topicId
}

function isActiveTopic(owner, topicId) {
  const topics = owner.application.getControllerForElementAndIdentifier(owner.element, 'comments--topics')
  return String(topics?.currentTopicId || '') === String(topicId)
}

function canRenderChips(owner, topicId, request, target) {
  return chipRequests.get(owner) === request && request.creativeId === owner.creativeId &&
    target.parentNode && owner.hasChannelChipsTarget && owner.channelChipsTarget === target &&
    isActiveTopic(owner, topicId)
}

export function refreshChannelChips(owner, topicId) {
  const target = owner.hasChannelChipsTarget ? owner.channelChipsTarget : null
  if (!target) return
  if (!owner.creativeId) return
  if (!topicId) {
    owner.clearChannelChips()
    return
  }

  // Source of truth for "what the user is looking at" is the topics
  // controller's currentTopicId, NOT the chip container's data-topic-id:
  // - On initial popup open the container is empty (no data-topic-id),
  //   so a stray broadcast for any topic in the same creative used to
  //   paint chips for the wrong topic.
  // - After the user switches topics the container's data-topic-id is
  //   stale until something repaints it, blocking legit updates.
  if (!isActiveTopic(owner, topicId)) return
  const request = { creativeId: owner.creativeId }
  chipRequests.set(owner, request)

  fetch(`/creatives/${owner.creativeId}/topics/${topicId}/channel_chips`, {
    headers: { Accept: 'text/html', 'X-Requested-With': 'XMLHttpRequest' },
    credentials: 'same-origin',
  })
    .then((r) => (r.ok ? r.text() : null))
    .then((html) => {
      if (!html || !canRenderChips(owner, topicId, request, target)) return
      // A newly attached channel (e.g. a fresh PR/Preview badge) is a "new
      // item" in the scroll row. Count chips before/after and scroll the new
      // one into view, but only when the user was already at the right edge.
      const row = owner.scrollRowElement
      const prevChipCount = row ? row.querySelectorAll('.channel-chip').length : 0
      const wasAtEnd = owner.isScrollRowAtEnd()
      target.outerHTML = html
      const newChipCount = row ? row.querySelectorAll('.channel-chip').length : 0
      if (wasAtEnd && newChipCount > prevChipCount) owner.scrollRowToEnd()
    })
    .catch((err) => console.warn('[presence] refresh channel chips failed:', err))
}

export function detachChannel(owner, event) {
  const btn = event.currentTarget
  const id = btn.dataset.channelId
  if (!id) return
  csrfFetch(`/channels/${id}`, {
    method: 'DELETE',
    headers: { Accept: 'application/json' },
  })
    .then((response) => response.status === 204 && !response.redirected && btn.closest('.channel-chip')?.remove())
    .catch((err) => console.warn('[presence] detach channel failed:', err))
}

// ── Agent task status polling ──────────────────────────

export function startAgentTaskPoll(owner) {
  if (owner.agentTaskPollHandle) return
  owner.agentTaskPollHandle = setInterval(() => owner.pollAgentTaskStatuses(), AGENT_TASK_POLL_INTERVAL)
}

export function stopAgentTaskPoll(owner) {
  if (owner.agentTaskPollHandle) {
    clearInterval(owner.agentTaskPollHandle)
    owner.agentTaskPollHandle = null
  }
}

export function maybeStopAgentTaskPoll(owner) {
  if (Object.keys(owner.activeAgentTasks).length === 0) owner.stopAgentTaskPoll()
}

export function pollAgentTaskStatuses(owner) {
  const allTaskIds = Object.values(owner.activeAgentTasks).flat()
  if (allTaskIds.length === 0) {
    owner.stopAgentTaskPoll()
    return
  }
  const requestedTaskIds = new Set(allTaskIds)

  csrfFetch(`/tasks/active_statuses?task_ids=${allTaskIds.join(',')}`, {
    headers: { Accept: 'application/json' },
  })
    .then((response) => {
      if (!response.ok) return null
      return response.json()
    })
    .then((data) => {
      if (!data) return
      // Task#active? decides what still deserves an indicator and a Stop
      // button, so the client never has to know the status vocabulary.
      const activeTaskIds = new Set(data.tasks.filter((t) => t.active).map((t) => t.id))

      // This response only speaks for the ids it was asked about. A task that
      // an agent_status message appended while the request was in flight was
      // never requested, so its absence here means nothing — keep it until a
      // poll that actually asked about it says otherwise.
      let changed = false
      Object.keys(owner.activeAgentTasks).forEach((agentId) => {
        const before = owner.activeAgentTasks[agentId].length
        owner.activeAgentTasks[agentId] = owner.activeAgentTasks[agentId].filter(
          (taskId) => activeTaskIds.has(taskId) || !requestedTaskIds.has(taskId),
        )
        if (owner.activeAgentTasks[agentId].length !== before) changed = true
        if (owner.activeAgentTasks[agentId].length === 0) owner.dropAgent(agentId)
      })

      if (changed) owner.renderTypingIndicator()
      owner.maybeStopAgentTaskPoll()
    })
    .catch((err) => console.warn('[presence] poll agent task statuses failed:', err))
}
