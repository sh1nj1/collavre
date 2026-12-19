// @ts-check
// Localized strings for the topic strip. They are handed down from the ERB
// partial as data attributes; the English literals are last-resort fallbacks
// for when the controller is mounted without them.
/** @type {Record<string, [string, string] | undefined>} */
const MESSAGES = {
    set_agent_error: ['topicSetAgentError', 'Unable to assign the agent to this topic.'],
    agent_assigned_title: ['topicAgentAssignedTitle', '%{name} is assigned to this topic — click to release'],
    clear_agent_confirm: ['topicClearAgentConfirm', 'Release %{name} from this topic? Every agent will be able to respond here again.'],
    create_error: ['topicCreateError', 'Unable to create the topic.'],
    update_error: ['topicUpdateError', 'Unable to update the topic.'],
    delete_error: ['topicDeleteError', 'Unable to delete the topic.'],
    archive_error: ['topicArchiveError', 'Unable to archive the topic.'],
    restore_error: ['topicRestoreError', 'Unable to restore the topic.'],
}

/**
 * @param {{element: HTMLElement}} controller
 * @param {string} key
 */
export function topicI18n(controller, key) {
    const message = MESSAGES[key]
    if (!message) return key

    const [dataKey, fallback] = message
    return controller.element.dataset[dataKey] || fallback
}
