// @ts-check
// Callers retain their own coercion; this function expects a string.
/** @param {string} text */
export function escapeHtmlText(text) {
    return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
}

/** @param {string} text */
export function escapeHtmlDoubleQuoted(text) {
    return escapeHtmlText(text).replace(/"/g, '&quot;')
}

/** @param {string} text */
export function escapeHtmlAttribute(text) {
    return escapeHtmlDoubleQuoted(text).replace(/'/g, '&#039;')
}

// Use with static markup and interpolations in text or quoted plain-text
// attributes. URLs, CSS, JavaScript, and nested HTML need their own handling.
/**
 * @param {TemplateStringsArray} strings
 * @param {...unknown} values
 */
export function safeHtml(strings, ...values) {
    return strings.reduce((html, part, index) =>
        html + escapeHtmlAttribute(String(values[index - 1] ?? '')) + part)
}
