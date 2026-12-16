/**
 * @jest-environment jsdom
 */
import { jest } from '@jest/globals'
import QuestionCardForm from '../question_card_form'

const labels = {
  title: 'Questions', yes: 'Yes', no: 'No', recommended: 'Recommended', other: 'Other',
  other_placeholder: 'Own answer', answer_placeholder: 'Answer', use_recommended: 'Use recommended',
  previous: 'Previous', next: 'Next', done: 'Done', cancel: 'Cancel', progress: '%{current} / %{total}',
  go_to: 'Go to %{number}', hint_navigate: 'Move', hint_done: 'Next', hint_cancel: 'Cancel',
}

const questions = () => [
  { id: 'q1', type: 'single_choice', header: 'Database', question: 'Which database?', allow_other: true,
    options: [{ label: 'PostgreSQL', description: 'Managed', recommended: true }, { label: 'SQLite' }] },
  { id: 'q2', type: 'multiple_choice', question: 'Which checks?', allow_other: true,
    options: [{ label: 'Lint' }, { label: 'Tests' }] },
  { id: 'q3', type: 'text', question: 'Branch?', default: 'main', placeholder: 'feature/...' },
  { id: 'q4', type: 'number', question: 'Workers?', min: 1, max: 8 },
  { id: 'q5', type: 'confirm', question: 'Deploy?', default: true },
]

const $ = selector => document.querySelector(selector)
const $$ = selector => [...document.querySelectorAll(selector)]
const options = () => $$('.question-card-option')
const selected = () => $$('.question-card-option--selected').map(o => o.dataset.optionLabel)
const field = () => $('.question-card-input')
const progress = () => $('.question-card-progress').textContent
const press = (key, target = $('.question-card-body'), init = {}) => {
  const event = new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, ...init })
  target.dispatchEvent(event)
  return event
}
const type = (value) => {
  field().value = value
  field().dispatchEvent(new Event('input', { bubbles: true }))
}

describe('QuestionCardForm', () => {
  let form, draft, onDone, onCancel, container

  const open = (overrides = {}) => {
    form = new QuestionCardForm({
      card: { title: 'Release plan', questions: questions() }, labels, draft, container, onDone, onCancel, ...overrides,
    })
    form.show()
    return form
  }

  beforeEach(() => {
    jest.useFakeTimers()
    container = document.createElement('div')
    document.body.appendChild(container)
    draft = { index: 0, answers: {} }
    onDone = jest.fn()
    onCancel = jest.fn()
  })

  afterEach(() => {
    form?.hide()
    document.body.innerHTML = ''
    jest.useRealTimers()
  })

  test('shows one question per card inside the chat container', () => {
    open()

    expect(form.isOpen()).toBe(true)
    expect(container.classList.contains('modal-dialog-container')).toBe(true)
    expect(container.querySelector('.modal-dialog-overlay--scoped')).not.toBeNull()
    expect(container.querySelector('.question-card-dialog.modal-dialog--scoped')).not.toBeNull()
    expect($('.modal-dialog-title').textContent).toBe('Release plan')
    expect($('.question-card-dialog').getAttribute('aria-label')).toBe('Release plan')
    expect(progress()).toBe('1 / 5')
    expect($('.question-card-chip').textContent).toBe('Database')
    expect($('.question-card-question').textContent).toBe('Which database?')
    expect(options().map(o => o.getAttribute('role'))).toEqual(['radio', 'radio'])
    expect(options()[0].querySelector('.question-card-badge').textContent).toBe('Recommended')
    expect(options()[0].querySelector('.question-card-option-desc').textContent).toBe('Managed')
    expect(options()[1].querySelector('.question-card-badge')).toBeNull()
    expect(field().placeholder).toBe('Own answer')
    expect($$('.question-card-dot')).toHaveLength(5)
    expect($$('.question-card-arrow').map(a => a.disabled)).toEqual([true, false])
    expect(document.activeElement).toBe($('.question-card-body'))
  })

  test('without a container or title it is a page dialog titled by its label', () => {
    open({ container: null, card: { questions: questions() }, onDone: undefined, onCancel: undefined })

    expect($('.question-card-dialog').parentElement).toBe(document.body)
    expect($('.modal-dialog--scoped')).toBeNull()
    expect($('.modal-dialog-title').textContent).toBe('Questions')
    form.done()
    form.show()
    form.cancel()
    expect(form.isOpen()).toBe(false)
  })

  test('arrows, dots and Left / Right keys move between cards within bounds', () => {
    open()
    const [prev, next] = $$('.question-card-arrow')

    next.click()
    expect(progress()).toBe('2 / 5')
    expect(options().map(o => o.getAttribute('role'))).toEqual(['checkbox', 'checkbox'])
    prev.click()
    expect(progress()).toBe('1 / 5')
    press('ArrowLeft')
    expect(progress()).toBe('1 / 5')
    expect(press('ArrowRight').defaultPrevented).toBe(true)
    expect(progress()).toBe('2 / 5')

    $$('.question-card-dot')[4].click()
    expect(progress()).toBe('5 / 5')
    expect($$('.question-card-arrow').map(a => a.disabled)).toEqual([false, true])
    press('ArrowRight')
    expect(progress()).toBe('5 / 5')
    expect($$('.question-card-dot--current')).toHaveLength(1)
  })

  test('a single-choice pick answers the card and moves on; picking again clears it', () => {
    open()

    options()[0].click()
    expect(selected()).toEqual(['PostgreSQL'])
    expect(options()[0].getAttribute('aria-checked')).toBe('true')
    expect($$('.question-card-dot')[0].classList.contains('question-card-dot--answered')).toBe(true)
    jest.runAllTimers()
    expect(progress()).toBe('2 / 5')

    $$('.question-card-arrow')[0].click()
    expect(selected()).toEqual(['PostgreSQL'])
    options()[0].click()
    expect(selected()).toEqual([])
    jest.runAllTimers()
    expect(progress()).toBe('1 / 5')
    expect(draft.answers.q1).toEqual({ selected: [], text: '' })
  })

  test('moving by hand cancels the pending move of a pick', () => {
    open()

    options()[1].click()
    $$('.question-card-dot')[3].click()
    jest.runAllTimers()

    expect(progress()).toBe('4 / 5')
  })

  test('a typed "other" answer replaces a single-choice pick, and a pick clears the typed answer', () => {
    open()

    press('2')
    expect(selected()).toEqual(['SQLite'])
    type('MySQL')
    expect(selected()).toEqual([])
    expect(draft.answers.q1).toEqual({ selected: [], text: 'MySQL' })
    press('1', field())
    expect(selected()).toEqual([])

    type('')
    press('1', field())
    expect(selected()).toEqual([])
    options()[0].click()
    expect(field().value).toBe('')
    expect(draft.answers.q1).toEqual({ selected: ['PostgreSQL'], text: '' })
  })

  test('multiple-choice picks combine with a typed answer and stay on the card', () => {
    draft.index = 1
    open()

    press('1')
    press('2')
    press('9')
    type('Docs')
    jest.runAllTimers()

    expect(progress()).toBe('2 / 5')
    expect(selected()).toEqual(['Lint', 'Tests'])
    expect(draft.answers.q2).toEqual({ selected: ['Lint', 'Tests'], text: 'Docs' })
  })

  test('a text card focuses its field and offers the recommended answer', () => {
    draft.index = 2
    open()

    expect(field().tagName).toBe('TEXTAREA')
    expect(field().placeholder).toBe('feature/...')
    expect(document.activeElement).toBe(field())
    expect($('.question-card-suggestion').textContent).toBe('Recommended main')
    $('.question-card-suggestion').click()
    expect(field().value).toBe('main')
    expect(draft.answers.q3.text).toBe('main')

    press('ArrowRight', field())
    expect(progress()).toBe('3 / 5')
    press('Enter', field(), { shiftKey: true })
    expect(progress()).toBe('3 / 5')
    press('Enter', field())
    expect(progress()).toBe('4 / 5')
  })

  test('a number card uses a bounded number field', () => {
    draft.index = 3
    open()

    expect([field().type, field().min, field().max, field().placeholder]).toEqual(['number', '1', '8', 'Answer'])
    expect($('.question-card-suggestion')).toBeNull()
    type('4')
    expect(draft.answers.q4.text).toBe('4')
    press('ArrowLeft', field())
    expect(progress()).toBe('4 / 5')
    type('')
    press('ArrowLeft', field())
    expect(progress()).toBe('3 / 5')
  })

  test('a number card without bounds leaves them unset', () => {
    open({ card: { questions: [{ id: 'q1', type: 'number', question: 'Count?' }] } })

    expect([field().min, field().max]).toEqual(['', ''])
  })

  test('a confirm card is a yes / no pick and Enter on the last card finishes', () => {
    draft.index = 4
    open()

    expect(options().map(o => o.dataset.optionLabel)).toEqual(['Yes', 'No'])
    expect(field()).toBeNull()
    options()[0].click()
    jest.runAllTimers()
    expect(progress()).toBe('5 / 5')

    expect(press('Enter', options()[0]).defaultPrevented).toBe(false)
    expect(form.isOpen()).toBe(true)
    press('Enter')

    expect(form.isOpen()).toBe(false)
    expect(onDone).toHaveBeenCalledWith({ q5: { selected: ['Yes'], text: '' } })
    expect(container.classList.contains('modal-dialog-container')).toBe(false)
    expect($('.modal-dialog-overlay')).toBeNull()
  })

  test('Done finishes from any card with the answers given so far', () => {
    open()

    type('MySQL')
    $('.question-card-done').click()

    expect(onDone).toHaveBeenCalledWith({ q1: { selected: [], text: 'MySQL' } })
    expect(onCancel).not.toHaveBeenCalled()
  })

  test('Cancel, Escape and the overlay dismiss the form and keep the draft for reopening', () => {
    open()
    press('2')
    jest.runAllTimers()
    $('.modal-dialog-btn-secondary').click()
    expect(form.isOpen()).toBe(false)

    open()
    expect(progress()).toBe('2 / 5')
    $$('.question-card-arrow')[0].click()
    expect(selected()).toEqual(['SQLite'])
    expect(press('Escape').defaultPrevented).toBe(true)
    expect(form.isOpen()).toBe(false)

    open()
    $('.modal-dialog-overlay').click()

    expect(onCancel).toHaveBeenCalledTimes(3)
    expect(onDone).not.toHaveBeenCalled()
    expect(press('ArrowRight', document.body).defaultPrevented).toBe(false)
  })

  test('a draft pointing past the last card opens on the last card', () => {
    draft.index = 9
    draft.answers = undefined
    open()

    expect(progress()).toBe('5 / 5')
    expect(draft.answers).toEqual({ q5: { selected: [], text: '' } })
  })

  test('keys with modifiers, during composition or from outside the dialog are left alone', () => {
    open()
    const outside = document.createElement('input')
    document.body.appendChild(outside)

    press('ArrowRight', $('.question-card-body'), { metaKey: true })
    press('ArrowRight', $('.question-card-body'), { isComposing: true })
    press('ArrowRight', outside)
    press('x')
    expect(progress()).toBe('1 / 5')

    press('ArrowRight', document.body)
    expect(progress()).toBe('2 / 5')
  })

  test('mouse and touch presses inside the dialog do not reach the chat behind it', () => {
    open()
    const seen = jest.fn()
    container.addEventListener('mousedown', seen)
    container.addEventListener('touchstart', seen)

    $('.question-card-dialog').dispatchEvent(new Event('mousedown', { bubbles: true }))
    $('.question-card-dialog').dispatchEvent(new Event('touchstart', { bubbles: true }))

    expect(seen).not.toHaveBeenCalled()
  })
})
