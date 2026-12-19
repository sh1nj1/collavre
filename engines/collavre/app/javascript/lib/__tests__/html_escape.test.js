import { escapeHtmlText, escapeHtmlDoubleQuoted, escapeHtmlAttribute, safeHtml } from '../html_escape'
import EntityListController from '../../controllers/entity_list_controller'
import TopicListController from '../../controllers/topic_list_controller'
import TopicSearchController from '../../controllers/topic_search_controller'

const value = `&<>"'`

test('text and attribute helpers keep their distinct quote contracts', () => {
    expect(escapeHtmlText(value)).toBe(`&amp;&lt;&gt;"'`)
    expect(escapeHtmlDoubleQuoted(value)).toBe(`&amp;&lt;&gt;&quot;'`)
    expect(escapeHtmlAttribute(value)).toBe('&amp;&lt;&gt;&quot;&#039;')
})

test.each([null, undefined, 0, false, '', value])('preserves entity picker coercion for %p', input => {
    expect(EntityListController.prototype._escape(input)).toBe(escapeHtmlDoubleQuoted(String(input == null ? '' : input)))
})

test.each([null, undefined, 0, false, '', value])('preserves topic list and search text coercion for %p', input => {
    const rendered = TopicListController.prototype.renderItem({ label: input })
    expect(rendered).toContain(`>${escapeHtmlText(String(input || ''))}</span>`)
    expect(TopicSearchController.prototype.renderItem({ label: input })).toBe(escapeHtmlText(input || ''))
})

test('topic search retains string-only input contract and create wrapper', () => {
    expect(() => TopicSearchController.prototype.renderItem({ label: 3 })).toThrow(TypeError)
    expect(TopicSearchController.prototype.renderItem({ label: value, isCreate: true })).toBe(`<span class="topic-create-option">${escapeHtmlText(value)}</span>`)
})

test('template interpolation preserves zero and false and omits nullish values', () => {
  expect(safeHtml`<span title="${'"&'}">${0}${null}${false}${undefined}${'<b>'}</span>`)
    .toBe('<span title="&quot;&amp;">0false&lt;b&gt;</span>')
  expect(safeHtml`<hr>`).toBe('<hr>')
})
