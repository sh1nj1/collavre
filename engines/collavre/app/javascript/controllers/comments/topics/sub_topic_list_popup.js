import { topicListModalHtml } from './topic_chip_html'
import { topicListPopupFor } from './topic_list_popup'
import { renderSubTopicCrumb, subTopicsOf } from './sub_topics'
import PopupToggleGuard from '../../../lib/popup_toggle_guard'
import { elementAnchor } from '../../../lib/common_popup'

// The list behind a parent chip's "↳ N" badge: the sub-topics of that topic,
// each with the passage it is about, its message count and its unread count.
// It is the only place sub-topics are listed, so the strip and the topic list
// keep to the topics the user named and ordered. The modal is a second
// topic-list controller, created lazily inside the chat box like the first.

const MODAL_ID = 'sub-topic-list-modal'

function modalOf(controller) {
    return controller.element.querySelector(`#${MODAL_ID}`)
}

function openPopup(controller) {
    const popup = topicListPopupFor(controller, modalOf(controller))
    return popup?.popup?.isOpen() ? popup : null
}

// The list hangs below the whole chip, so it never covers the badge that
// closes it.
function chipFor(controller, parentId) {
    return controller.listTarget.querySelector(`.topic-sub-count[data-parent-topic-id="${CSS.escape(String(parentId))}"]`)
        ?.closest('.topic-tag')
}

function listData(controller, parentId) {
    const { dataset } = controller.element
    return {
        subTopics: subTopicsOf(controller, parentId),
        currentTopicId: controller.currentTopicId,
        canManage: Boolean(controller.canManageTopics),
        labels: {
            messageCount: dataset.subTopicMessageCountText || '%{count} messages',
            archive: dataset.subTopicArchiveText || 'Archive sub-topic',
            remove: dataset.subTopicDeleteText || 'Delete sub-topic',
        },
    }
}

function createModal(controller) {
    const modal = document.createElement('div')
    modal.id = MODAL_ID
    modal.className = 'common-popup sub-topic-list-popup'
    modal.style.display = 'none'
    modal.dataset.controller = 'topic-list'
    modal.innerHTML = topicListModalHtml(controller.element.dataset.subTopicSearchPlaceholderText || 'Search sub-topics...')
    controller.element.appendChild(modal)
    return modal
}

function markExpanded(controller, parentId) {
    controller.listTarget.querySelectorAll('.topic-sub-count').forEach(badge => {
        badge.setAttribute('aria-expanded', String(badge.dataset.parentTopicId === String(parentId)))
    })
}

function show(controller, popup, parentId) {
    controller._subTopicListParentId = String(parentId)
    // The chip is re-rendered with the strip, so it is looked up again
    // whenever the popup re-places itself.
    const anchor = () => elementAnchor(chipFor(controller, parentId))()
    popup.openForSubTopics(
        listData(controller, parentId),
        anchor,
        item => controller.selectTopic(item.id, { userInitiated: true }),
        controller.element
    )
    markExpanded(controller, parentId)
}

// Swallows the click that follows the press which closed the list.
function toggleGuard(controller) {
    return (controller._subTopicListToggleGuard ||= new PopupToggleGuard())
}

// Returns true once the list is (being) opened, so the caller can refresh the
// counts its rows show.
export function toggleSubTopicList(controller, event) {
    // The badge sits on the parent chip, whose own click selects the topic.
    event.stopPropagation()
    if (toggleGuard(controller).consume()) return false

    const parentId = event.currentTarget.dataset.parentTopicId
    const existing = modalOf(controller)
    if (existing) {
        const popup = topicListPopupFor(controller, existing)
        if (popup) show(controller, popup, parentId)
        return true
    }

    const modal = createModal(controller)
    requestAnimationFrame(() => {
        const popup = topicListPopupFor(controller, modal)
        if (popup) show(controller, popup, parentId)
    })
    return true
}

function prepareSubTopicListToggle(controller, event) {
    const open = openPopup(controller) &&
        controller._subTopicListParentId === event.currentTarget.dataset.parentTopicId
    toggleGuard(controller).prepare(event, Boolean(open))
}

// Every event of a "↳ N" badge (see BADGE_ACTIONS in ./sub_topics). True when
// the event opened the list.
export function handleBadgeEvent(controller, event) {
    if (event.type === 'click') return toggleSubTopicList(controller, event)
    if (event.type === 'pointerdown') prepareSubTopicListToggle(controller, event)
    else if (event.type === 'pointerup') toggleGuard(controller).finish(event)
    else toggleGuard(controller).cancel(event)
    return false
}

// The strip was re-rendered: the breadcrumb and the open list follow the
// topics (a renamed, deleted or newly started sub-topic), and the list closes
// once no sub-topic is left.
export function afterStripRender(controller) {
    renderSubTopicCrumb(controller)
    refreshOpenSubTopicList(controller)
}

// Also called when only the counts changed, which does not re-render the strip.
export function refreshOpenSubTopicList(controller) {
    const popup = openPopup(controller)
    if (!popup) return

    const parentId = controller._subTopicListParentId
    const data = listData(controller, parentId)
    if (!data.subTopics.length) return popup.close()

    popup.updateSubTopics(data)
    markExpanded(controller, parentId)
}

export function handleSubTopicListClose(controller, event) {
    if (event?.target?.id !== MODAL_ID) return false

    controller._subTopicListParentId = null
    markExpanded(controller, null)
    return true
}
