// @ts-check
/** @param {string | number} creativeId */
export function getCreativeLabelFromDom(creativeId) {
  /** @type {(HTMLElement & {descriptionHtml?: string}) | null} */
  const row = document.querySelector(`creative-tree-row[creative-id="${creativeId}"]`)
  if (!row) return getWorkspaceLabel(creativeId)
  const descriptionHtml = row.descriptionHtml || row.dataset?.descriptionHtml || ''
  if (!descriptionHtml) return getWorkspaceLabel(creativeId)
  const tmp = document.createElement('template')
  tmp.innerHTML = descriptionHtml
  return (tmp.content.textContent || '').trim()
}

/** @param {string | number} creativeId */
function getWorkspaceLabel(creativeId) {
  /** @type {HTMLElement | null} */
  const link = document.querySelector(`.creative-workspace-tree-row[data-creative-id="${creativeId}"] .creative-workspace-tree-link`)
  return link ? (link.dataset.originalLabel || link.textContent).trim() : null
}


/**
 * @param {string | number} creativeId
 * @param {{creativeLabels?: Record<string, string>}} payload
 */
export function getCreativeDropLabel(creativeId, payload) {
  const carriedLabel = payload.creativeLabels?.[creativeId]
  return getCreativeLabelFromDom(creativeId) ||
    (typeof carriedLabel === 'string' && carriedLabel) || String(creativeId)
}
