// @ts-check
/** @param {HTMLElement} button */
export function approvalRequestOptions(button) {
  /** @type {HTMLTextAreaElement | HTMLInputElement | null | undefined} */
  const field = button.closest('.comment-item')?.querySelector('[data-approval-reason]')
  const reason = field?.value
  const csrf = document.querySelector('meta[name=csrf-token]')
  if (!(csrf instanceof HTMLMetaElement)) throw new Error('Missing CSRF meta tag')
  return {
    method: 'POST',
    headers: {
      'X-CSRF-Token': csrf.content,
      'Content-Type': 'application/json',
      'Accept': 'text/html'
    },
    body: JSON.stringify({ reason, request_id: button.dataset.requestId })
  }
}
