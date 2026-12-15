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

// `agentState` is the agent's live status, or undefined for a human typer.
// `labels` is the indicator's dataset, which carries the localized state names.
export function buildTypingEntry({ name, user, isAgent, agentState, labels }) {
  const entry = document.createElement('span')
  entry.className = 'typing-entry'
  const state = isAgent ? (agentState === 'streaming' ? 'working' : 'waiting') : 'typing'
  entry.dataset.state = state
  entry.title = labels[`${state}Text`]
  entry.setAttribute('role', 'img')
  entry.setAttribute('aria-label', `${name} — ${entry.title}`)
  entry.append(avatarWrapper(user, name), name)
  return entry
}
