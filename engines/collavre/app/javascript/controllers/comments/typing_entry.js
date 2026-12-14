// One participant in the chat typing row: avatar + name. An agent carries its
// activity on the entry itself (`data-state`), which the stylesheet turns into a
// ripple while it is streaming and a static ring while it waits; a human keeps
// the plain "name ..." label.

function avatarImage(url) {
  const img = document.createElement('img')
  img.src = url
  img.alt = ''
  img.width = img.height = 20
  img.className = 'avatar comment-presence-avatar'
  return img
}

function avatarInitial(user, name) {
  const initial = document.createElement('span')
  initial.className = 'avatar-initial'
  initial.textContent = user?.initial || Array.from(name || '')[0] || ''
  return initial
}

function avatarWrapper(user, name) {
  const wrapper = document.createElement('span')
  wrapper.className = 'avatar-wrapper'
  wrapper.setAttribute('aria-hidden', 'true')
  if (user?.avatar_url) wrapper.appendChild(avatarImage(user.avatar_url))
  if (user?.default_avatar || !user?.avatar_url) wrapper.appendChild(avatarInitial(user, name))
  return wrapper
}

function describeAgentState(entry, name, working, labels) {
  entry.dataset.state = working ? 'working' : 'waiting'
  entry.title = working ? labels.workingText : labels.waitingText
  entry.setAttribute('role', 'img')
  entry.setAttribute('aria-label', `${name} — ${entry.title}`)
}

// `agentState` is the agent's live status, or undefined for a human typer.
// `labels` is the indicator's dataset, which carries the localized state names.
export function buildTypingEntry({ name, user, isAgent, agentState, labels }) {
  const entry = document.createElement('span')
  entry.className = 'typing-entry'
  if (isAgent) describeAgentState(entry, name, agentState === 'streaming', labels)
  if (user || isAgent) entry.appendChild(avatarWrapper(user, name))
  entry.append(isAgent ? name : `${name} ...`)
  return entry
}
