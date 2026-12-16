// Question card answers: the view model of each question, what counts as an
// answer, and the text the answers become in the chat input. An answer is
// { selected: [option labels], text: '' } — text is the typed answer, or the
// "other" answer of a choice question.

const CHOICE_TYPES = ['single_choice', 'multiple_choice', 'confirm']

function confirmOptions(question, labels) {
  return [true, false].map(value => ({
    label: value ? labels.yes : labels.no,
    recommended: question.default === value,
  }))
}

// What the form renders for a question: its options (if any), whether several
// may be picked, and the kind of typed input offered beside them.
export function questionView(question, labels) {
  const choice = CHOICE_TYPES.includes(question.type)
  const confirm = question.type === 'confirm'
  let input = question.type === 'number' ? 'number' : 'text'
  if (choice) input = !confirm && question.allow_other !== false ? 'other' : null
  return {
    options: confirm ? confirmOptions(question, labels) : (choice ? question.options || [] : null),
    multiple: question.type === 'multiple_choice',
    input,
    suggestion: choice || question.default == null ? null : String(question.default),
  }
}

export function emptyAnswer() {
  return { selected: [], text: '' }
}

export function answerText(answer) {
  if (!answer) return ''
  return [...answer.selected, answer.text.trim()].filter(Boolean).join(', ')
}

export function isAnswered(answer) {
  return answerText(answer) !== ''
}

// Pick or unpick an option. A single-choice pick replaces both the previous
// pick and a typed "other" answer.
export function toggleOption(answer, label, multiple) {
  const picked = answer.selected.includes(label)
  if (multiple) {
    answer.selected = picked ? answer.selected.filter(l => l !== label) : [...answer.selected, label]
  } else {
    answer.selected = picked ? [] : [label]
    answer.text = ''
  }
  return !picked
}

function quote(question) {
  const text = question.header ? `**${question.header}** — ${question.question}` : question.question
  return text.split('\n').map(line => `> ${line}`).join('\n')
}

// The answered questions as markdown: each question quoted, its answer below.
// A blank line keeps the answer out of the quote.
export function buildAnswerText(questions, answers) {
  return questions
    .filter(question => isAnswered(answers[question.id]))
    .map(question => `${quote(question)}\n\n${answerText(answers[question.id])}`)
    .join('\n\n')
}

// Add the answers after whatever is already typed, and let the form's input
// listeners (draft, resize, submit state) see the change.
export function insertAnswerText(textarea, text) {
  const existing = textarea.value.trimEnd()
  textarea.value = existing ? `${existing}\n\n${text}\n\n` : `${text}\n\n`
  textarea.dispatchEvent(new Event('input', { bubbles: true }))
  textarea.focus()
  textarea.setSelectionRange(textarea.value.length, textarea.value.length)
  textarea.scrollTop = textarea.scrollHeight
}
