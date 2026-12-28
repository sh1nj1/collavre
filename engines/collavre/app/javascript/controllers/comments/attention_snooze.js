export function positionSnoozeMenu(container, currentTarget) {
    if (!currentTarget.open) return

    const menu = currentTarget.querySelector(".attention-snooze-menu")
    const list = container.getBoundingClientRect()
    const trigger = currentTarget.getBoundingClientRect()
    const gap = 4
    const below = Math.min(list.bottom, window.innerHeight) - trigger.bottom - gap
    const above = trigger.top - Math.max(list.top, 0) - gap

    // Measure unconstrained height again when reopening after a scroll.
    menu.style.maxHeight = ""
    menu.style.maxWidth = `${list.right - list.left}px`
    const { height, width } = menu.getBoundingClientRect()
    const openAbove = height > below && above > below
    menu.classList.toggle("opens-above", openAbove)
    menu.style.maxHeight = `${Math.max(0, openAbove ? above : below)}px`
    menu.style.right = `${Math.min(0, trigger.right - list.left - width)}px`
}
