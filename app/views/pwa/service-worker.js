// FCM v1 sends the destination alongside the notification. Older senders
// put it in the notification itself.
self.addEventListener('push', (event) => {
  if (!event.data) return
  let payload
  try {
    payload = event.data.json()
  } catch {
    return
  }
  if (!payload?.notification) return

  const { title, body, data, click_action } = payload.notification
  const path = payload.data?.path || data?.path || click_action
  event.waitUntil(self.registration.showNotification(title, {
    body,
    data: { ...data, path }
  }).catch((error) => {
    console.error('notification error', error)
  }))
})

self.addEventListener('notificationclick', (event) => {
  event.notification.close()
  const path = event.notification.data?.path
  if (!path) return

  let destination
  try {
    destination = new URL(path, self.location.origin)
  } catch {
    return
  }
  if (destination.origin !== self.location.origin) return

  event.waitUntil(self.clients.matchAll({ type: 'window' }).then((windows) => {
    const existing = windows.find(client => client.url === destination.href && client.focus)
    if (existing) return existing.focus()
    return self.clients.openWindow?.(destination.href)
  }))
})
