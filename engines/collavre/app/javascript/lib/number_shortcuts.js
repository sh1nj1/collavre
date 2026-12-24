// How long after "$1" a further digit still means a literal amount ("$10").
const AMOUNT_WINDOW_MS = 300

const MODIFIERS = ['ctrlKey', 'metaKey', 'altKey', 'shiftKey']

function isPlainTyping(event) {
  if (event.defaultPrevented || event.isComposing || event.keyCode === 229) return false
  return !MODIFIERS.some((modifier) => event[modifier])
}

// The digit typed by a keydown or beforeinput event, or null.
function typedDigit(event) {
  if (!isPlainTyping(event)) return null
  if (event.type === 'beforeinput' && event.inputType !== 'insertText') return null
  const text = event.type === 'beforeinput' ? event.data : event.key
  return /^[0-9]$/.test(text) ? text : null
}

// Lets the digits 1-9 typed into `textarea` pick the matching row of `popup`.
export function bindNumberShortcuts(popup, textarea) {
  // The last "$" + digit insertion, kept only while it is still untouched.
  let recentPrompt = null

  function select(event) {
    const digit = typedDigit(event)
    const index = Number(digit) - 1
    if (!event.cancelable || !popup.isOpen() || index < 0 || index >= popup.items.length) return

    event.preventDefault()
    const { value, selectionStart } = textarea
    popup.handleItemSelect(index)
    if (value.slice(0, selectionStart) === '$' && textarea.value !== value) {
      recentPrompt = { digit, value: textarea.value, end: textarea.selectionStart, at: performance.now() }
    }
  }

  function isUntouched({ value, end, at }) {
    return performance.now() - at < AMOUNT_WINDOW_MS && textarea.value === value &&
      textarea.selectionStart === end && textarea.selectionEnd === end
  }

  textarea.addEventListener('keydown', select)
  // Virtual keyboards may only supply the digit on beforeinput.
  textarea.addEventListener('beforeinput', (event) => {
    const last = recentPrompt
    recentPrompt = null
    // A fast second digit turns "$1" into literal "$10": put the typed text
    // back and let the browser append this digit to it.
    if (last && typedDigit(event) && isUntouched(last)) {
      textarea.setRangeText('$' + last.digit, 0, last.end, 'end')
    } else {
      select(event)
    }
  })
  textarea.addEventListener('input', () => { recentPrompt = null })
}
