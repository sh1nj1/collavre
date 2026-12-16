/**
 * @jest-environment jsdom
 */
import {
  answerText, buildAnswerText, emptyAnswer, insertAnswerText, isAnswered, questionView, toggleOption,
} from '../question_card_answers'

const labels = { yes: 'Yes', no: 'No' }

describe('questionView', () => {
  test('choice questions offer their options and, unless turned off, an "other" answer', () => {
    const options = [{ label: 'A' }, { label: 'B' }]
    expect(questionView({ type: 'single_choice', options }, labels))
      .toEqual({ options, multiple: false, input: 'other', suggestion: null })
    expect(questionView({ type: 'multiple_choice', options, allow_other: false }, labels))
      .toEqual({ options, multiple: true, input: null, suggestion: null })
    expect(questionView({ type: 'single_choice' }, labels).options).toEqual([])
  })

  test('confirm is a yes / no choice that recommends its default', () => {
    expect(questionView({ type: 'confirm', default: false }, labels)).toEqual({
      options: [{ label: 'Yes', recommended: false }, { label: 'No', recommended: true }],
      multiple: false, input: null, suggestion: null,
    })
    expect(questionView({ type: 'confirm' }, labels).options.map(o => o.recommended)).toEqual([false, false])
  })

  test('text and number questions offer a typed answer and suggest their default', () => {
    expect(questionView({ type: 'text' }, labels)).toEqual({ options: null, multiple: false, input: 'text', suggestion: null })
    expect(questionView({ type: 'number', default: 4 }, labels))
      .toEqual({ options: null, multiple: false, input: 'number', suggestion: '4' })
  })
})

describe('answers', () => {
  test('an answer is its picks followed by the typed text', () => {
    expect(answerText(undefined)).toBe('')
    expect(isAnswered(emptyAnswer())).toBe(false)
    expect(isAnswered({ selected: [], text: '   ' })).toBe(false)
    expect(answerText({ selected: ['A', 'B'], text: ' more ' })).toBe('A, B, more')
    expect(isAnswered({ selected: ['A'], text: '' })).toBe(true)
  })

  test('a single-choice pick replaces the previous pick and typed answer; picking again clears it', () => {
    const answer = { selected: ['A'], text: 'other' }
    expect(toggleOption(answer, 'B', false)).toBe(true)
    expect(answer).toEqual({ selected: ['B'], text: '' })
    expect(toggleOption(answer, 'B', false)).toBe(false)
    expect(answer.selected).toEqual([])
  })

  test('multiple-choice picks add up and keep the typed answer', () => {
    const answer = { selected: ['A'], text: 'other' }
    expect(toggleOption(answer, 'B', true)).toBe(true)
    expect(answer).toEqual({ selected: ['A', 'B'], text: 'other' })
    expect(toggleOption(answer, 'A', true)).toBe(false)
    expect(answer.selected).toEqual(['B'])
  })
})

describe('buildAnswerText', () => {
  const questions = [
    { id: 'q1', header: 'Database', question: 'Which database?\nFor production.' },
    { id: 'q2', question: 'Skipped?' },
    { id: 'q3', question: 'Workers?' },
  ]

  test('quotes each answered question above its answer and skips the rest', () => {
    const answers = { q1: { selected: ['PostgreSQL'], text: '' }, q2: emptyAnswer(), q3: { selected: [], text: '4' } }
    expect(buildAnswerText(questions, answers)).toBe(
      '> **Database** — Which database?\n> For production.\n\nPostgreSQL\n\n> Workers?\n\n4'
    )
    expect(buildAnswerText(questions, {})).toBe('')
  })
})

describe('insertAnswerText', () => {
  test('puts the answers after the typed text, notifies the form and moves the caret to the end', () => {
    const textarea = document.createElement('textarea')
    document.body.appendChild(textarea)
    const inputs = []
    textarea.addEventListener('input', () => inputs.push(textarea.value))

    insertAnswerText(textarea, '> Q\n\nA')
    expect(textarea.value).toBe('> Q\n\nA\n\n')

    textarea.value = 'Draft  \n'
    insertAnswerText(textarea, '> Q\n\nA')
    expect(textarea.value).toBe('Draft\n\n> Q\n\nA\n\n')
    expect(inputs).toHaveLength(2)
    expect(document.activeElement).toBe(textarea)
    expect(textarea.selectionStart).toBe(textarea.value.length)
  })
})
