// @ts-check
/** @param {{el: Element, event: Pick<MouseEvent, "clientX">}} options */
export function horizontalHit({ el, event }) {
  const rect = el.getBoundingClientRect()
  return event.clientX < rect.left + rect.width / 2 ? 'left' : 'right'
}

/** @param {{el: Element, hit: true | string}} options */
export function previewDrop({ el, hit }) {
  const className = `dnd-over-${hit === true ? 'into' : hit}`
  el.classList.add(className)
  return () => el.classList.remove(className)
}
