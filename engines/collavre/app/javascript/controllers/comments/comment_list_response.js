// @ts-check
/**
 * @param {Response} response
 * @param {HTMLElement} element
 */
export async function throwCommentListError(response, element) {
  let message = element.dataset.noPermissionText || 'No permission'
  try {
    const payload = await response.json()
    message = payload.error || message
  } catch (_error) {
    // Keep the fallback when the error body is not JSON.
  }
  throw Object.assign(new Error(message), { status: response.status })
}

/**
 * @param {{element: HTMLElement, creativeId: string | number, loadedPageHasNewer?: boolean}} controller
 * @param {Response} response
 * @param {{creativeId: string | number, superseded?: boolean, pagination?: boolean}} options
 */
export function syncCommentListHeaders(controller, response, { creativeId, superseded, pagination }) {
  if (superseded || pagination || creativeId !== controller.creativeId) return
  controller.loadedPageHasNewer = response.headers.get('X-Has-Newer-Comments') === 'true'
  const { element } = controller
  if (String(creativeId) !== element.dataset.creativeId) return

  const progress = response.headers.get('X-Creative-Progress')
  /** @type {(HTMLElement & {value: number}) | null} */
  const bar = element.querySelector('creative-header-progress')
  if (bar && progress !== null && !bar.hasAttribute('data-row-progress')) bar.value = Number(progress)
}
