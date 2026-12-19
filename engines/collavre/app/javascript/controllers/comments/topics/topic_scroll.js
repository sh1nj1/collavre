// @ts-check
// Smoothly centre the selected chip in the horizontally scrolling strip. A
// wheel or touch gesture on the strip interrupts it (handleTopicScrollInput),
// and an interrupted strip is left where the user put it until the next
// user-initiated selection clears the flag.

/**
 * @typedef {object} ScrollState
 * @property {Element} listTarget
 * @property {number | null} _topicScrollFrame
 * @property {boolean} _popupClosed
 * @property {boolean} _topicScrollInterrupted
 * @property {number} _topicScrollInterruptionVersion
 */
export const TOPIC_SCROLL_DURATION = 250

/** @param {number} progress */
export function easeOutCubic(progress) {
    return 1 - ((1 - progress) ** 3)
}

/**
 * @param {Element} list
 * @param {Element} topic
 */
export function centeredScrollLeft(list, topic) {
    const listRect = list.getBoundingClientRect()
    const topicRect = topic.getBoundingClientRect()
    const maxLeft = Math.max(0, list.scrollWidth - list.clientWidth)
    return Math.max(0, Math.min(
        maxLeft,
        list.scrollLeft + topicRect.left + (topicRect.width / 2)
            - listRect.left - (listRect.width / 2),
    ))
}

/** @param {ScrollState} controller */
export function cancelProgrammaticScroll(controller) {
    if (controller._topicScrollFrame === null) return

    cancelAnimationFrame(controller._topicScrollFrame)
    controller._topicScrollFrame = null
}

/**
 * @param {ScrollState} controller
 * @param {Element} topic
 */
export function scrollTopicIntoView(controller, topic) {
    if (controller._popupClosed || controller._topicScrollInterrupted) return

    cancelProgrammaticScroll(controller)
    const list = controller.listTarget
    const targetLeft = centeredScrollLeft(list, topic)
    const startLeft = list.scrollLeft
    const distance = targetLeft - startLeft
    if (Math.abs(distance) < 1) return

    const startedAt = performance.now()
    /** @type {FrameRequestCallback} */
    const step = now => {
        const progress = Math.min((now - startedAt) / TOPIC_SCROLL_DURATION, 1)
        list.scrollLeft = startLeft + (distance * easeOutCubic(progress))
        if (progress < 1) {
            controller._topicScrollFrame = requestAnimationFrame(step)
        } else {
            controller._topicScrollFrame = null
        }
    }
    controller._topicScrollFrame = requestAnimationFrame(step)
}

/** @param {ScrollState} controller */
export function interruptProgrammaticScroll(controller) {
    controller._topicScrollInterruptionVersion += 1
    controller._topicScrollInterrupted = true
    cancelProgrammaticScroll(controller)
}
