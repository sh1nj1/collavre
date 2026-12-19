// @ts-check
/**
 * @typedef {string | number} SourceId
 * @typedef {{id: SourceId, start: number, end: number, text?: string}} SourceRange
 * @typedef {{kind: 'creative' | 'comment', text: string, ranges?: SourceRange[], scopeId?: SourceId | null, review?: boolean}} SourceQuote
 * @typedef {{creativeId?: SourceId, commentId?: SourceId, text?: string, review?: boolean,
 *   anchors?: Array<SourceQuote & {id?: SourceId}>, chatDestinationUrl?: string, url?: string}} QuotePayload
 */
import { compactText } from './quote_text_ranges'

const ITEM_SELECTOR = '.comment-has-quote-source'
export const TRIGGER_SELECTOR = [
  `${ITEM_SELECTOR} .comment-content blockquote`,
  `${ITEM_SELECTOR} .comment-quoted-block`,
  `${ITEM_SELECTOR} .comment-creative-quote-source`,
].join(', ')
const COMMENT_BODY_SELECTOR = '.comment-content'
const QUESTION_MARK = /^\s*❓\s*/u

/**
 * @param {Element} content
 * @returns {Element[]}
 */
function topBlockquotes(content) {
  return [...content.querySelectorAll('blockquote')].filter((quote) => {
    const outer = quote.parentElement?.closest('blockquote')
    return !outer || !content.contains(outer)
  })
}

/** @param {Element} element */
function quoteText(element) {
  return element.textContent.replace(QUESTION_MARK, '').trim()
}

/** @param {HTMLElement} item */
function payloadOf(item) {
  try {
    return /** @type {QuotePayload} */ (JSON.parse(item.dataset.quoteSource || '{}'))
  } catch {
    return {}
  }
}

// The quotes a trigger stands for: its own quote for a blockquote, every
// quote of the message for the source link or the legacy quoted block.
/** @param {Element} trigger */
export function quotesForTrigger(trigger) {
  /** @type {HTMLElement | null} */
  const item = trigger.closest(ITEM_SELECTOR)
  if (!item) return { quotes: [], payload: {} }
  const payload = payloadOf(item)
  const kind = payload.creativeId ? 'creative' : 'comment'
  const scopeId = payload.creativeId || payload.commentId
  const anchors = (payload.anchors || []).map(anchor => ({
    ...anchor,
    ...(payload.review && { review: true }),
    scopeId: anchor.kind === kind ? (anchor.id ?? scopeId) : null,
  }))
  /** @type {(text: string) => SourceQuote} */
  const legacy = text => ({ kind, text, ranges: [], scopeId, ...(payload.review && { review: true }) })

  if (trigger.tagName === 'BLOCKQUOTE') {
    const text = quoteText(trigger)
    const anchor = matchingAnchor(trigger, anchors, text)
    return { quotes: [anchor || legacy(text)], payload }
  }

  if (anchors.length) return { quotes: anchors, payload }
  const firstQuote = item.querySelector(`${COMMENT_BODY_SELECTOR} blockquote`)
  const text = payload.text || (firstQuote ? quoteText(firstQuote) : '')
  return { quotes: text ? [legacy(text)] : [], payload }
}

/**
 * @param {Element} trigger
 * @param {SourceQuote[]} anchors
 * @param {string} text
 */
function matchingAnchor(trigger, anchors, text) {
  const content = trigger.closest(COMMENT_BODY_SELECTOR)
  const positional = content ? anchors[topBlockquotes(content).indexOf(trigger)] : undefined
  /** @param {SourceQuote | undefined} candidate */
  const matchesText = candidate => compactText(candidate?.text || '') === compactText(text)
  return matchesText(positional) ? positional : anchors.find(matchesText) || positional
}
