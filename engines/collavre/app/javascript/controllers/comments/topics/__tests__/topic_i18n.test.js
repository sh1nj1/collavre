/** @jest-environment jsdom */
import { topicI18n } from '../topic_i18n'

test('prefers the localized string handed down by the partial', () => {
    const element = document.createElement('div')
    element.dataset.topicCreateError = 'Localized'

    expect(topicI18n({ element }, 'create_error')).toBe('Localized')
})

test('falls back to English, and to the key itself when unknown', () => {
    const controller = { element: document.createElement('div') }

    expect(topicI18n(controller, 'delete_error')).toBe('Unable to delete the topic.')
    expect(topicI18n(controller, 'agent_assigned_title')).toContain('%{name}')
    expect(topicI18n(controller, 'nope')).toBe('nope')
})
