import { consumeDialogEscape } from './modal_dialog'
/**
 * Question Card Form — a slide dialog for the questions an agent asked
 * (Collavre::QuestionCard). One question per card; the arrows, the dots and
 * the Left/Right keys move between cards. Any question may be left unanswered.
 *
 * Uses the shared .modal-dialog pattern, like the command args form.
 * The caller owns `draft` ({ index, answers }), so a cancelled form reopens
 * where it was left.
 */
import { emptyAnswer, isAnswered, questionView, toggleOption } from './question_card_answers'

const ADVANCE_DELAY_MS = 180
const TEXT_FIELD_SELECTOR = 'input, textarea'

function el(tag, className, text) {
  const node = document.createElement(tag)
  if (className) node.className = className
  if (text != null) node.textContent = text
  return node
}

function button(className, text, onClick) {
  const node = el('button', className, text)
  node.type = 'button'
  node.addEventListener('click', onClick)
  return node
}

function format(template, values) {
  return Object.entries(values).reduce((text, [key, value]) => text.replace(`%{${key}}`, value), template)
}

export default class QuestionCardForm {
  /**
   * @param {Object}   opts
   * @param {Object}   opts.card      - { title, questions }
   * @param {Object}   opts.labels    - i18n texts (collavre.question_card.*)
   * @param {Object}   opts.draft     - { index, answers }, mutated as the user answers
   * @param {Element}  opts.container - if set, the dialog is scoped inside this element
   * @param {Function} opts.onDone    - called with the answers when the user finishes
   * @param {Function} opts.onCancel  - called when the form is dismissed
   */
  constructor({ card, labels, draft, container, onDone, onCancel }) {
    this.card = card
    this.questions = card.questions
    this.labels = labels
    this.draft = draft
    this.draft.answers ||= {}
    this.draft.index = Math.min(this.draft.index || 0, this.questions.length - 1)
    this.container = container || null
    this.onDone = onDone || (() => {})
    this.onCancel = onCancel || (() => {})
    this.dialog = null
    this._handleKeydown = this._handleKeydown.bind(this)
  }

  show() {
    this.hide()
    this._buildModal()
    this._renderSlide()
    document.addEventListener('keydown', this._handleKeydown, true)
  }

  hide() {
    clearTimeout(this._advanceTimer)
    this.overlay?.remove()
    this.dialog?.remove()
    this.overlay = null
    this.dialog = null
    this.container?.classList.remove('modal-dialog-container')
    document.removeEventListener('keydown', this._handleKeydown, true)
  }

  // False once the page that held the dialog is gone (a navigation replaced it).
  isOpen() {
    return !!this.dialog?.isConnected
  }

  get index() {
    return this.draft.index
  }

  get question() {
    return this.questions[this.index]
  }

  get answer() {
    return (this.draft.answers[this.question.id] ||= emptyAnswer())
  }

  get isLast() {
    return this.index === this.questions.length - 1
  }

  cancel() {
    this.hide()
    this.onCancel()
  }

  done() {
    this.hide()
    this.onDone(this.draft.answers)
  }

  go(index) {
    if (index < 0 || index >= this.questions.length || index === this.index) return
    clearTimeout(this._advanceTimer)
    this.draft.index = index
    this._renderSlide()
  }

  // Enter: on to the next question, or finish from the last one.
  advance() {
    if (this.isLast) this.done()
    else this.go(this.index + 1)
  }

  // --- Private ---

  _buildModal() {
    const scoped = !!this.container
    const host = this.container || document.body
    const scope = suffix => (scoped ? ` modal-dialog${suffix}--scoped` : '')
    this.container?.classList.add('modal-dialog-container')

    this.overlay = el('div', `modal-dialog-overlay${scope('-overlay')} open`)
    this.overlay.addEventListener('click', () => this.cancel())
    host.appendChild(this.overlay)

    this.dialog = el('div', `modal-dialog question-card-dialog${scope('')} open`)
    this.dialog.setAttribute('role', 'dialog')
    this.dialog.setAttribute('aria-label', this.card.title || this.labels.title)
    this.dialog.addEventListener('mousedown', e => e.stopPropagation())
    this.dialog.addEventListener('touchstart', e => e.stopPropagation())

    const header = el('div', 'modal-dialog-header question-card-header')
    header.appendChild(el('span', 'modal-dialog-title', this.card.title || this.labels.title))
    this.progress = el('span', 'question-card-progress')
    header.appendChild(this.progress)

    this.body = el('div', 'modal-dialog-body question-card-body')
    this.body.tabIndex = -1

    this.dialog.append(header, this.body, this._buildNav(), this._buildFooter())
    host.appendChild(this.dialog)
  }

  _buildNav() {
    const nav = el('div', 'question-card-nav')
    this.prevButton = button('question-card-arrow', '←', () => this.go(this.index - 1))
    this.prevButton.setAttribute('aria-label', this.labels.previous)
    this.nextButton = button('question-card-arrow', '→', () => this.go(this.index + 1))
    this.nextButton.setAttribute('aria-label', this.labels.next)

    const dots = el('div', 'question-card-dots')
    this.dots = this.questions.map((_question, index) => {
      const dot = button('question-card-dot', '', () => this.go(index))
      dot.setAttribute('aria-label', format(this.labels.go_to, { number: index + 1 }))
      dots.appendChild(dot)
      return dot
    })

    nav.append(this.prevButton, dots, this.nextButton)
    return nav
  }

  _buildFooter() {
    const footer = el('div', 'modal-dialog-footer')
    const hints = el('div', 'modal-dialog-hints question-card-hints')
    const hintKeys = [['← →', this.labels.hint_navigate], ['↵', this.labels.hint_done], ['ESC', this.labels.hint_cancel]]
    hintKeys.forEach(([key, text]) => {
      const hint = el('span', 'modal-dialog-hint')
      hint.append(el('kbd', null, key), ` ${text}`)
      hints.appendChild(hint)
    })
    footer.append(
      hints,
      button('modal-dialog-btn modal-dialog-btn-secondary', this.labels.cancel, () => this.cancel()),
      button('modal-dialog-btn modal-dialog-btn-primary question-card-done', this.labels.done, () => this.done()),
    )
    return footer
  }

  _renderSlide() {
    const question = this.question
    const view = questionView(question, this.labels)
    this.view = view
    this.field = null
    this.optionButtons = []
    this.body.replaceChildren()

    if (question.header) this.body.appendChild(el('span', 'question-card-chip', question.header))
    this.body.appendChild(el('p', 'question-card-question', question.question))
    if (view.options) this.body.appendChild(this._buildOptions(view))
    if (view.suggestion) this.body.appendChild(this._buildSuggestion(view.suggestion))
    if (view.input) this.body.appendChild(this._buildInput(question, view))

    this._renderStatus()
    this._focusSlide(view)
  }

  _renderStatus() {
    this.progress.textContent = format(this.labels.progress, { current: this.index + 1, total: this.questions.length })
    this.prevButton.disabled = this.index === 0
    this.nextButton.disabled = this.isLast
    this.dots.forEach((dot, index) => {
      dot.classList.toggle('question-card-dot--current', index === this.index)
      dot.classList.toggle('question-card-dot--answered', isAnswered(this.draft.answers[this.questions[index].id]))
    })
  }

  _focusSlide(view) {
    const field = view.options ? null : this.body.querySelector(TEXT_FIELD_SELECTOR)
    ;(field || this.body).focus({ preventScroll: true })
  }

  _buildOptions(view) {
    const list = el('div', 'question-card-options')
    list.setAttribute('role', view.multiple ? 'group' : 'radiogroup')
    this.optionButtons = view.options.map((option, index) => {
      const item = button('question-card-option', null, () => this._pick(option.label))
      item.setAttribute('role', view.multiple ? 'checkbox' : 'radio')
      item.dataset.optionLabel = option.label

      const main = el('span', 'question-card-option-main')
      main.appendChild(el('span', 'question-card-option-label', option.label))
      if (option.recommended) main.appendChild(el('span', 'question-card-badge', this.labels.recommended))
      if (option.description) main.appendChild(el('span', 'question-card-option-desc', option.description))

      item.append(el('kbd', 'question-card-option-key', String(index + 1)), main)
      list.appendChild(item)
      return item
    })
    this._renderOptions()
    return list
  }

  _renderOptions() {
    this.optionButtons.forEach((item) => {
      const picked = this.answer.selected.includes(item.dataset.optionLabel)
      item.setAttribute('aria-checked', String(picked))
      item.classList.toggle('question-card-option--selected', picked)
    })
  }

  _pick(label) {
    const picked = toggleOption(this.answer, label, this.view.multiple)
    if (this.field && !this.view.multiple) this.field.value = ''
    this._renderOptions()
    this._renderStatus()
    // A single-choice pick answers the question, so move on to the next one.
    if (picked && !this.view.multiple && !this.isLast) {
      clearTimeout(this._advanceTimer)
      this._advanceTimer = setTimeout(() => this.go(this.index + 1), ADVANCE_DELAY_MS)
    }
  }

  _buildSuggestion(suggestion) {
    const use = button('question-card-suggestion', null, () => {
      this.field.value = suggestion
      this._typed()
      this.field.focus()
    })
    use.title = this.labels.use_recommended
    use.append(el('span', 'question-card-badge', this.labels.recommended), ` ${suggestion}`)
    return use
  }

  _buildInput(question, view) {
    const number = view.input === 'number'
    const field = el(number || view.input === 'other' ? 'input' : 'textarea', 'modal-dialog-input question-card-input')
    if (number) {
      field.type = 'number'
      field.step = 'any'
      if (question.min != null) field.min = question.min
      if (question.max != null) field.max = question.max
    } else if (view.input === 'other') {
      field.type = 'text'
      field.setAttribute('aria-label', this.labels.other)
    } else {
      field.rows = 3
    }
    field.placeholder = question.placeholder ||
      (view.input === 'other' ? this.labels.other_placeholder : this.labels.answer_placeholder)
    field.value = this.answer.text
    field.addEventListener('input', () => this._typed())
    this.field = field
    return field
  }

  // A typed answer replaces a single-choice pick; with several picks it adds to them.
  _typed() {
    this.answer.text = this.field.value
    if (this.view.options && !this.view.multiple && this.field.value.trim()) {
      this.answer.selected = []
      this._renderOptions()
    }
    this._renderStatus()
  }

  _handleKeydown(event) {
    if (consumeDialogEscape(event, this.dialog)) {
      return this.cancel()
    }
    if (this._ignoresKey(event)) return

    const typing = event.target.matches?.(TEXT_FIELD_SELECTOR)
    if (event.key === 'Enter') return this._handleEnter(event, typing)
    // Arrow and digit keys belong to a text field while it holds text.
    if (typing && event.target.value !== '') return
    if (!this._handleArrow(event) && !typing) this._handleDigit(event)
  }

  // Shortcuts of the browser, text being composed, and keys typed elsewhere.
  _ignoresKey(event) {
    if (event.metaKey || event.ctrlKey || event.altKey || event.isComposing) return true
    return !this.dialog.contains(event.target) && event.target !== document.body
  }

  _handleArrow(event) {
    const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key]
    if (!step) return false
    event.preventDefault()
    this.go(this.index + step)
    return true
  }

  // Enter moves on; Shift+Enter is a line break in a text answer, and Enter on
  // a button keeps pressing that button.
  _handleEnter(event, typing) {
    if (event.shiftKey || (!typing && event.target.matches?.('button'))) return
    event.preventDefault()
    this.advance()
  }

  _handleDigit(event) {
    const option = this.view.options?.[Number(event.key) - 1]
    if (!option) return
    event.preventDefault()
    this._pick(option.label)
  }
}
