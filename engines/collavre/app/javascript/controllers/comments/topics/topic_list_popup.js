import { loadArchive } from './deferred_archive'
import { allMessagesLabel, topicListModalHtml } from './topic_chip_html'
import { groupSubTopics } from './sub_topics'

// The searchable topic-list popup (topic_list_controller), opened from the
// strip's list button or a feature card. Its modal is created lazily inside
// this.element (#comments-popup) so it is caged within the chat box.

const MODAL_ID = 'topic-list-modal'

export function topicListData(controller) {
    const { dataset } = controller.element
    return {
        // Sub-topics are listed behind their topic's "↳ N" badge instead.
        topics: groupSubTopics(controller.topics || []).roots.filter(topic =>
            !controller.attentionTopicId || String(topic.id) !== String(controller.systemTopicId)),
        archivedTopics: controller.archiveDeferred ? [] : controller.archivedTopics || [],
        mainTopicId: controller.mainTopicId,
        allMessagesLabel: allMessagesLabel(controller),
        canManage: Boolean(controller.canManageTopics),
        reservedTopicIds: [controller.mainTopicId, controller.systemTopicId].filter(Boolean),
        labels: {
            archive: dataset.topicArchiveText || 'Archive',
            unarchive: dataset.topicUnarchiveText || 'Restore',
            remove: dataset.topicDeleteText || 'Delete',
        }
    }
}

export function topicListPopupFor(controller, modal) {
    return modal && controller.application.getControllerForElementAndIdentifier(modal, 'topic-list')
}

export function setTopicListButtonExpanded(controller, expanded) {
    if (controller.hasTopicListButtonTarget) {
        controller.topicListButtonTarget.setAttribute('aria-expanded', String(expanded))
    }
}

function createTopicListModal(controller) {
    const modal = document.createElement('div')
    modal.id = MODAL_ID
    modal.className = 'common-popup'
    modal.style.display = 'none'
    modal.dataset.controller = 'topic-list'
    modal.innerHTML = topicListModalHtml(controller.element.dataset.topicSearchPlaceholderText || 'Search topics...')
    // Append into the chat box (this.element === #comments-popup) so the popup
    // is caged within it and shares its stacking context.
    controller.element.appendChild(modal)
    return modal
}

export function openTopicListPopup(controller, event) {
    if (controller.topicListToggleGuard.consume()) return

    const btnRect = event.currentTarget.getBoundingClientRect()

    const openWith = (popup) => {
        loadArchive(controller)
        popup.openForTopics(
            topicListData(controller),
            btnRect,
            (item) => controller.selectTopic(item.id, { userInitiated: true }),
            controller.element
        )
        setTopicListButtonExpanded(controller, true)
    }

    const existing = document.getElementById(MODAL_ID)
    if (existing) {
        const popup = topicListPopupFor(controller, existing)
        if (popup?.popup?.isOpen()) {
            popup?.close()
            setTopicListButtonExpanded(controller, false)
        } else if (popup) {
            openWith(popup)
        }
        return
    }

    const modal = createTopicListModal(controller)
    requestAnimationFrame(() => {
        const popup = topicListPopupFor(controller, modal)
        if (popup) openWith(popup)
        else console.error('topic-list controller not found after creation')
    })
}

export function topicListOpen(controller) {
    return topicListPopupFor(controller, controller.element.querySelector(`#${MODAL_ID}`))?.popup?.isOpen()
}

export function refreshOpenTopicListPopup(controller) {
    const popup = topicListPopupFor(controller, controller.element.querySelector(`#${MODAL_ID}`))
    if (popup?.popup?.isOpen()) popup.updateTopics(topicListData(controller))
}

export function prepareTopicListToggle(controller, event) {
    const popup = topicListPopupFor(controller, document.getElementById(MODAL_ID))
    controller.topicListToggleGuard.prepare(event, Boolean(popup?.popup?.isOpen()))
}
