export function appendMentionAvatar(item, user) {
  if (!user.avatar_url) return
  const avatar = document.createElement('img')
  avatar.src = user.avatar_url
  avatar.width = 20
  avatar.height = 20
  avatar.className = 'avatar'
  avatar.alt = ''
  item.appendChild(avatar)
}
