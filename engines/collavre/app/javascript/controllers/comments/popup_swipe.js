// @ts-check
const COMPOSER_SURFACES = `
  #typing-indicator-row, #typing-scroll-viewport, #typing-indicator,
  #new-comment-form, #new-comment-form > textarea.shared-input-surface,
  #new-comment-form > .comment-bottom, #new-comment-form > .comment-bottom > .comment-actions
`

/**
 * @param {{element: Element, hasHeaderTarget: boolean, headerTarget: Element, hasTitleTarget: boolean, titleTarget: Element}} popup
 * @param {Element} target
 */
export function canStartDismissSwipe(popup, target) {
  if (target.tagName === 'TEXTAREA' && target.scrollHeight > target.clientHeight) return false

  // Match the touched surface itself so nested popups never inherit dismissal.
  return target === popup.element ||
    (popup.hasHeaderTarget && target === popup.headerTarget) ||
    (popup.hasTitleTarget && target === popup.titleTarget) ||
    target.matches(COMPOSER_SURFACES)
}
