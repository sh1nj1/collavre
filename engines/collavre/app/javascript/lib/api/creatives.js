import csrfFetch from './csrf_fetch'

const JSON_HEADERS = { Accept: 'application/json' }

function invalidateWorkspaceTreeOnSuccess(response) {
  if (response.ok && typeof document !== 'undefined') {
    document.dispatchEvent(new CustomEvent('workspace-tree:invalidate'))
  }
  return response
}

// csrfFetch resolves for any HTTP status, and a failed JSON request carries a
// JSON error body that must not be mistaken for creative data.
function parseJson(response) {
  if (!response.ok) throw new Error(`Creative request failed: ${response.status}`)
  return response.json()
}

export function get(id) {
  return csrfFetch(`/creatives/${id}.json`, {
    headers: JSON_HEADERS,
  }).then(parseJson)
}

export function loadChildren(url) {
  return csrfFetch(url, { headers: JSON_HEADERS }).then(parseJson)
}

// Browse the creative tree for the picker popup. Returns the lightweight
// simple payload ([{ id, description, progress, has_children }]) for the
// children of `parentId`, or the roots when `parentId` is null/undefined.
export function browse(parentId) {
  const params = new URLSearchParams({ simple: 'true' })
  if (parentId != null) params.set('id', parentId)

  return csrfFetch(`/creatives.json?${params.toString()}`, {
    headers: JSON_HEADERS,
  }).then(parseJson)
}

export function search(query, { simple = false } = {}) {
  const params = new URLSearchParams()
  if (query != null) params.set('search', query)
  if (simple) params.set('simple', 'true')

  const queryString = params.toString()
  const url = queryString ? `/creatives.json?${queryString}` : '/creatives.json'

  return csrfFetch(url, {
    headers: JSON_HEADERS,
  }).then(parseJson)
}

export function createFromTitle(title) {
  const body = new FormData()
  body.append('creative[description]', title)
  body.append('creative[content_type_input]', 'markdown')
  body.append('creative[markdown_source]', title)
  body.append('creative[markdown_editor]', 'rich')

  return csrfFetch('/creatives', {
    method: 'POST',
    headers: JSON_HEADERS,
    body,
  }).then((response) => {
    if (!response.ok) throw new Error(`Failed to create creative: ${response.status}`)
    invalidateWorkspaceTreeOnSuccess(response)
    return response.json()
  })
}

async function announceSave(response) {
  if (!response.ok) return response
  let data
  try {
    data = await response.clone().json()
  } catch {
    return invalidateWorkspaceTreeOnSuccess(response)
  }
  const detail = { content: data?.workspace_content, createdUnder: data?.workspace_parent_id }
  document.dispatchEvent(new CustomEvent('workspace-tree:invalidate', { detail }))
  return response
}

export function save(action, method, form) {
  return csrfFetch(action, {
    method,
    headers: JSON_HEADERS,
    body: form instanceof FormData ? form : new FormData(form),
  }).then(announceSave)
}

export function linkExisting(parentId, originId) {
  const body = new FormData()
  if (parentId != null) body.append('creative[parent_id]', parentId)
  if (originId != null) body.append('creative[origin_id]', originId)

  return csrfFetch('/creatives', {
    method: 'POST',
    headers: JSON_HEADERS,
    body,
  }).then(invalidateWorkspaceTreeOnSuccess)
}

// No blanket invalidation: the caller announces `creative-destroyed` with the
// server-confirmed ids, which lets the sidebar drop them in place.
export function destroy(id, withChildren = false) {
  const query = withChildren ? '?delete_with_children=true&background=true' : ''
  return csrfFetch(`/creatives/${id}${query}`, {
    method: 'DELETE',
    headers: JSON_HEADERS,
  })
}

export function archive(id) {
  return csrfFetch(`/creatives/${id}/archive`, {
    method: 'PATCH',
  }).then(invalidateWorkspaceTreeOnSuccess)
}

export function unarchive(id) {
  return csrfFetch(`/creatives/${id}/unarchive`, {
    method: 'PATCH',
  }).then(invalidateWorkspaceTreeOnSuccess)
}

export function unconvert(id) {
  return csrfFetch(`/creatives/${id}/unconvert`, {
    method: 'POST',
    headers: JSON_HEADERS,
  }).then(invalidateWorkspaceTreeOnSuccess)
}

export function updateMetadata(id, data) {
  const body = new FormData()
  body.append('data', JSON.stringify(data))

  return csrfFetch(`/creatives/${id}/update_metadata`, {
    method: 'PATCH',
    headers: JSON_HEADERS,
    body,
  })
}

const creativesApi = {
  get,
  loadChildren,
  browse,
  search,
  createFromTitle,
  save,
  linkExisting,
  destroy,
  archive,
  unarchive,
  unconvert,
  updateMetadata,
}

export default creativesApi
