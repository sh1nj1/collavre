/**
 * @jest-environment jsdom
 */
import { Application } from '@hotwired/stimulus'
import QuestionCardController from '../question_card_controller'

const card = {
  title: 'Plan',
  questions: [
    { id: 'q1', type: 'single_choice', question: 'Which database?', allow_other: true,
      options: [{ label: 'PostgreSQL' }, { label: 'SQLite' }] },
    { id: 'q2', type: 'text', question: 'Anything else?' },
  ],
}
const labels = {
  title: 'Questions', yes: 'Yes', no: 'No', recommended: 'Recommended', other: 'Other', other_placeholder: 'Own',
  answer_placeholder: 'Answer', use_recommended: 'Use', previous: 'Previous', next: 'Next', done: 'Done',
  cancel: 'Cancel', progress: '%{current} / %{total}', go_to: 'Go to %{number}', hint_navigate: 'Move',
  hint_done: 'Next', hint_cancel: 'Cancel',
}
const attr = value => JSON.stringify(value).replace(/"/g, '&quot;')
const cardHtml = (commentId) => `
  <div class="comment-item">
    <div class="question-card" data-controller="question-card" data-question-card-comment-id-value="${commentId}"
         data-question-card-card-value="${attr(card)}" data-question-card-labels-value="${attr(labels)}">
      <button type="button" class="question-card-open" data-action="question-card#open">Answer</button>
    </div>
  </div>`
const form = '<form id="new-comment-form"><textarea></textarea></form>'

describe('QuestionCardController', () => {
  let application

  async function mount(html) {
    document.body.innerHTML = html
    application = Application.start()
    application.register('question-card', QuestionCardController)
    await Promise.resolve()
  }

  const $ = selector => document.querySelector(selector)
  const openButton = () => $('.question-card-open')
  const textarea = () => $('#new-comment-form textarea')

  afterEach(() => {
    application?.stop()
    document.body.innerHTML = ''
  })

  it('opens the form over the chat and puts the answers in the chat input as quotes', async () => {
    await mount(`<div id="comments-popup">${cardHtml(1)}${form}</div>`)
    const clicks = []
    $('.comment-item').addEventListener('click', () => clicks.push('message'))

    openButton().click()
    openButton().click()

    expect(clicks).toEqual([])
    expect(document.querySelectorAll('.question-card-dialog')).toHaveLength(1)
    expect($('#comments-popup > .question-card-dialog')).not.toBeNull()
    $('.question-card-option').click()
    $('.question-card-done').click()

    expect($('.question-card-dialog')).toBeNull()
    expect(textarea().value).toBe('> Which database?\n\nPostgreSQL\n\n')
    expect(document.activeElement).toBe(textarea())

    openButton().click()
    expect($('.question-card-option--selected')).toBeNull()
  })

  it('finishing without an answer leaves the chat input as it was', async () => {
    await mount(`<div id="comments-popup">${cardHtml(2)}${form}</div>`)
    textarea().value = 'Draft'

    openButton().click()
    $('.question-card-done').click()

    expect(textarea().value).toBe('Draft')
    expect(document.activeElement).toBe(textarea())
  })

  it('a cancelled form reopens with its answers', async () => {
    await mount(`<div id="comments-popup">${cardHtml(3)}${form}</div>`)

    openButton().click()
    $('.question-card-input').value = 'MySQL'
    $('.question-card-input').dispatchEvent(new Event('input', { bubbles: true }))
    $('.modal-dialog-btn-secondary').click()
    expect(textarea().value).toBe('')
    expect(document.activeElement).toBe(textarea())

    openButton().click()

    expect($('.question-card-input').value).toBe('MySQL')
  })

  it('stays open and still delivers the answers when its message is re-rendered', async () => {
    await mount(`<div id="comments-popup">${cardHtml(4)}${form}</div>`)

    openButton().click()
    $('.comment-item').outerHTML = cardHtml(4)
    await Promise.resolve()
    openButton().click()

    expect(document.querySelectorAll('.question-card-dialog')).toHaveLength(1)
    $('.question-card-option').click()
    $('.question-card-done').click()
    expect(textarea().value).toBe('> Which database?\n\nPostgreSQL\n\n')
  })

  it('outside the chat popup it opens as a page dialog', async () => {
    await mount(`${cardHtml(5)}${form}`)

    openButton().click()

    expect($('body > .question-card-dialog')).not.toBeNull()
    $('.modal-dialog-btn-secondary').click()
  })

  it('opens again after a navigation dropped the page that held the open form', async () => {
    await mount(`<div id="comments-popup">${cardHtml(7)}${form}</div>`)
    openButton().click()

    document.body.innerHTML = `<div id="comments-popup">${cardHtml(7)}${form}</div>`
    await Promise.resolve()
    openButton().click()

    expect(document.querySelectorAll('.question-card-dialog')).toHaveLength(1)
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }))
    expect($('.question-card-dialog')).toBeNull()
  })

  it('does nothing where there is no chat input', async () => {
    await mount(cardHtml(6))

    openButton().click()

    expect($('.question-card-dialog')).toBeNull()
  })
})
