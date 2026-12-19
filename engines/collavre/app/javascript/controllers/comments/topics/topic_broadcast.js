// @ts-check
import { invalidateCreativeTree } from '../../../lib/creative_tree_invalidation'

/**
 * @param {{loadTopics: () => void, dispatch: (name: string, options: CustomEventInit) => void}} controller
 * @param {{action?: string, cron_changed?: boolean, topic_id?: string | number | null}} data
 */
export function handleTopicNotification(controller, data) {
    if (data.action === "cron_changed" || data.cron_changed) {
        invalidateCreativeTree()
        controller.loadTopics()
        return true
    }

    if (data.action === "token_usage_changed") {
        controller.dispatch("token-usage-changed", { detail: { topicId: data.topic_id } })
        return true
    }

    return false
}
