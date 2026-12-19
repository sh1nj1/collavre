// @ts-check
/**
 * @param {Element} block
 * @param {Range | undefined} range
 * @param {Document} doc
 */
function centerSource(block, range, doc) {
  // Center the first highlighted line even if its row or message is taller
  // than the viewport.
  const line = range?.getClientRects?.()[0]
  if (!line) {
    block?.scrollIntoView?.({ behavior: 'smooth', block: 'center' })
    return
  }

  const container = block.closest('#comments-list, .sub-topic-source-body, .creative-workspace-shell > main')
  const pane = container && container.scrollHeight > container.clientHeight ? container : null
  const scroller = pane || doc.scrollingElement
  if (!scroller) return
  const top = pane ? pane.getBoundingClientRect().top + pane.clientTop : 0
  scroller.scrollBy({
    top: line.top + line.height / 2 - top - scroller.clientHeight / 2,
    behavior: 'smooth',
  })
}

/**
 * @param {{win: Window, blocks: Element[], doc: Document}} active
 * @param {Range | undefined} range
 * @param {() => boolean} isActive
 */
export function scrollToSource(active, range, isActive) {
  // Prepending chat history may queue a scroll to the bottom for this frame.
  active.win.requestAnimationFrame(() => {
    if (isActive()) centerSource(active.blocks[0], range, active.doc)
  })
}
