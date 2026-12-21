import { $createRangeSelection } from 'lexical'

export function selectionAtDrop(root, event) {
  const doc = root?.ownerDocument
  let range = doc?.caretRangeFromPoint?.(event.clientX, event.clientY)
  if (!range) {
    const point = doc?.caretPositionFromPoint?.(event.clientX, event.clientY)
    if (point) {
      range = doc.createRange()
      range.setStart(point.offsetNode, point.offset)
      range.collapse(true)
    }
  }
  if (range && root.contains(range.startContainer)) {
    const selection = $createRangeSelection()
    selection.applyDOMRange(range)
    return selection
  }
  return null
}
