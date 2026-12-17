import { escapeHtmlAttribute, escapeHtmlText } from '../lib/html_escape'
import { topicMarkerHtml } from '../lib/topic_markers'
import SearchableListController from './searchable_list_controller'

import { ICON_ARCHIVE, ICON_RESTORE } from './comments/topics/topic_chip_html'

// The controls of a topic row, in the order they are shown: archive (or
// restore) sits left of delete, as on a topic chip. Each one is handled by the
// topics controller the popup lives in.
const ROW_ACTIONS = {
    archive: { className: 'archive-topic-btn', handler: 'archiveTopic', icon: ICON_ARCHIVE },
    unarchive: { className: 'unarchive-topic-btn', handler: 'unarchiveTopic', icon: ICON_RESTORE },
    remove: { className: 'delete-topic-btn', handler: 'deleteTopic', icon: '&times;' },
}

export default class extends SearchableListController {
    static targets = ['input', 'list', 'close']

    openForTopics(data, anchorRect, onSelectCallback, boundsElement = null) {
        this.onSelectCallback = onSelectCallback
        this.inputTarget.value = ''
        this.updateTopics(data)
        this._openList(anchorRect, boundsElement)
    }

    // The sub-topics of one topic (comments/topics/sub_topic_list_popup): each
    // row shows the passage the sub-topic is about and its message count.
    openForSubTopics(data, anchorRect, onSelectCallback, boundsElement = null) {
        this.onSelectCallback = onSelectCallback
        this.inputTarget.value = ''
        this.updateSubTopics(data)
        this._openList(anchorRect, boundsElement)
    }

    updateSubTopics({ subTopics = [], currentTopicId = null, canManage = false, labels = {} }) {
        this.updateListItems(subTopics.map(topic => ({
            id: topic.id,
            // Searched text: the name and the passage it was started from.
            label: `${topic.name} ${topic.anchor_quote || ''}`,
            subTopic: topic,
            current: String(topic.id) === String(currentTopicId),
            canManage,
            labels,
        })))
    }

    _openList(anchorRect, boundsElement) {
        super.open(anchorRect, boundsElement)
        if (this.isMobile()) {
            // Autofocusing the search box raises the virtual keyboard, which covers
            // the very list the user just asked to see. Drop focus instead — tapping
            // the box still opens the keyboard when the user actually wants to search.
            this._blurActiveElement()
            return
        }
        requestAnimationFrame(() => this.inputTarget.focus())
    }

    // `canManage` adds the row controls; `reservedTopicIds` are the topics the
    // server recreates (Main, the inbox's System), which are never restored.
    updateTopics({ topics = [], archivedTopics = [], mainTopicId = null, allMessagesLabel = 'All Messages', canManage = false, reservedTopicIds = [], labels = {} } = {}) {
        this.updateListItems(this._buildItems({ topics, archivedTopics, mainTopicId, allMessagesLabel, canManage, reservedTopicIds, labels }))
    }

    isMobile() {
        return window.innerWidth <= 600
    }

    _blurActiveElement() {
        const active = document.activeElement
        if (active && active !== document.body && typeof active.blur === 'function') active.blur()
    }

    // Mirrors the chips of the strip: Main is never archived, and an archived
    // topic is restored unless it is a reserved one.
    _topicActions(topic, archived, { canManage, mainTopicId, reservedTopicIds }) {
        if (!canManage || topic.read_only) return []
        const id = String(topic.id)
        if (!archived) return String(mainTopicId || '') === id ? ['remove'] : ['archive', 'remove']
        return reservedTopicIds.some(reserved => String(reserved) === id) ? ['remove'] : ['unarchive', 'remove']
    }

    _buildItems({ topics, archivedTopics, mainTopicId, allMessagesLabel, canManage, reservedTopicIds, labels }) {
        const main = mainTopicId ? topics.find(t => String(t.id) === String(mainTopicId)) : null
        const others = topics.filter(t => !main || String(t.id) !== String(mainTopicId))
        const topicItem = (topic, archived) => {
            const unreadCount = Number(topic.unread_count)
            return {
                id: topic.id,
                label: `#${topic.name}`,
                name: topic.name,
                marker: topicMarkerHtml(topic, this.element),
                archived,
                unreadCount: Number.isFinite(unreadCount) ? unreadCount : 0,
                actions: this._topicActions(topic, archived, { canManage, mainTopicId, reservedTopicIds }),
                labels
            }
        }
        const items = []
        if (main) items.push(topicItem(main, false))
        others.forEach(t => items.push(topicItem(t, false)))
        items.push({ id: '', label: `📋 ${allMessagesLabel}`, archived: false })
        archivedTopics.forEach(t => items.push(topicItem(t, true)))
        return items
    }

    _onInput() {
        const q = this.inputTarget.value.toLowerCase().trim()
        if (!q) { this.setItems(this._allItems); return }
        const filtered = this._allItems.filter(i => (i.label || '').toLowerCase().includes(q))
        this.setItems(filtered)
    }

    handleInputKeydown(event) {
        if (this.handleKey(event)) return
        if (event.key === 'Escape') this.close()
    }

    select(item) {
        if (this.onSelectCallback) this.onSelectCallback(item)
        this.close()
    }

    _sameText(a, b) {
        const compact = text => String(text || '').replace(/\s+/gu, ' ').trim()
        return compact(a) === compact(b)
    }

    _subTopicItemHtml({ subTopic, current, canManage, labels }) {
        const count = Number(subTopic.message_count) || 0
        const countTitle = escapeHtmlAttribute(String(labels.messageCount || '').replace('%{count}', count))
        // A short passage is the name itself; only a longer one adds a line.
        const quote = subTopic.anchor_quote && !this._sameText(subTopic.anchor_quote, subTopic.name)
            ? `<span class="sub-topic-list-item-quote">${escapeHtmlText(subTopic.anchor_quote)}</span>`
            : ''
        const unread = Number(subTopic.unread_count) || 0
        const unreadBadge = unread > 0 ? `<span class="topic-unread-badge">${unread}</span>` : ''
        // Archive sits left of delete, as on a topic chip.
        const archive = canManage
            ? `<button type="button" class="archive-topic-btn sub-topic-list-item-archive" data-popup-row-control data-action="click->comments--topics#archiveTopic" data-id="${escapeHtmlAttribute(String(subTopic.id))}" title="${escapeHtmlAttribute(labels.archive || '')}" aria-label="${escapeHtmlAttribute(labels.archive || '')}">${ICON_ARCHIVE}</button>`
            : ''
        const remove = canManage
            ? `<button type="button" class="delete-topic-btn sub-topic-list-item-delete" data-popup-row-control data-action="click->comments--topics#deleteTopic" data-id="${escapeHtmlAttribute(String(subTopic.id))}" title="${escapeHtmlAttribute(labels.remove || '')}" aria-label="${escapeHtmlAttribute(labels.remove || '')}">&times;</button>`
            : ''
        return `<span class="topic-list-item sub-topic-list-item${current ? ' sub-topic-list-item--current' : ''}" ${this._countTarget(subTopic.id)}>` +
            `<span class="sub-topic-list-item-text"><span class="topic-list-item-label"><span aria-hidden="true">↳</span> ${escapeHtmlText(String(subTopic.name || ''))}</span>${quote}</span>` +
            `<span class="sub-topic-list-item-count" title="${countTitle}" aria-label="${countTitle}">💬 ${count}</span>${unreadBadge}${archive}${remove}</span>`
    }

    _rowActionsHtml({ id, actions = [], labels = {} }) {
        if (!actions.length) return ''
        const topicId = escapeHtmlAttribute(String(id))
        const buttons = actions.map(action => {
            const { className, handler, icon } = ROW_ACTIONS[action]
            const label = escapeHtmlAttribute(labels[action] || '')
            return `<button type="button" class="${className}" data-popup-row-control data-action="click->comments--topics#${handler}" data-id="${topicId}" title="${label}" aria-label="${label}">${icon}</button>`
        })
        return `<span class="topic-list-item-actions">${buttons.join('')}</span>`
    }

    _countTarget(id) {
        return id ? `data-comments--topics-target="countRow" data-id="${escapeHtmlAttribute(String(id))}"` : ''
    }

    renderItem(item) {
        if (item.subTopic) return this._subTopicItemHtml(item)

        // A topic shows its marker (# or ⚡) before its name; the label keeps
        // "#name" so searching for "#" still matches every topic.
        const escaped = item.marker
            ? `${item.marker}${escapeHtmlText(String(item.name))}`
            : escapeHtmlText(String(item.label || ''))
        const unreadBadge = item.unreadCount > 0
            ? `<span class="topic-unread-badge">${item.unreadCount}</span>`
            : ''
        const actions = this._rowActionsHtml(item)
        if (item.archived) {
            return `<span class="topic-list-item topic-list-item--archived" ${this._countTarget(item.id)}>${ICON_ARCHIVE}<span class="topic-list-item-label">${escaped}</span>${unreadBadge}${actions}</span>`
        }
        return `<span class="topic-list-item" ${this._countTarget(item.id)}><span class="topic-list-item-label">${escaped}</span>${unreadBadge}${actions}</span>`
    }

    dispatchClose(reason) {
        this.onSelectCallback = null
        super.dispatchClose(reason)
    }
}
