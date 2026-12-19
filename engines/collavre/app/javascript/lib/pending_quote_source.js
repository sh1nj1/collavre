// @ts-check
/** @typedef {import('./quote_trigger').SourceQuote} SourceQuote */
export const PENDING_KEY = 'collavre:pending-quote-source'
const PENDING_TTL_MS = 30000

/**
 * @param {SourceQuote[]} quotes
 * @param {Window} win
 * @param {string | number | null} [commentId]
 */
export function storePending(quotes, win, commentId = null) {
  try {
    const plain = quotes.map(({ kind, text, ranges, scopeId, review }) => ({ kind, text, ranges, scopeId, review }))
    win.sessionStorage.setItem(PENDING_KEY, JSON.stringify({ quotes: plain, at: Date.now(), commentId }))
  } catch {
    // Storage unavailable (private mode): the page opens without the highlight.
  }
}

/**
 * @param {Window} win
 * @param {string | number | null} commentId
 */
export function takePending(win, commentId) {
  try {
    const raw = win.sessionStorage.getItem(PENDING_KEY)
    if (!raw) return null
    /** @type {{at: number, commentId?: string | number | null, quotes: SourceQuote[]}} */
    const pending = JSON.parse(raw)
    const fresh = Date.now() - pending.at <= PENDING_TTL_MS
    if (fresh && String(pending.commentId ?? '') !== String(commentId ?? '')) return null
    win.sessionStorage.removeItem(PENDING_KEY)
    return fresh ? pending.quotes : null
  } catch {
    return null
  }
}
