/** @jest-environment jsdom */
import { Application } from '@hotwired/stimulus'
import TranslationTermController from '../translation_term_controller'
import TermLanguagesController from '../term_languages_controller'

let application

afterEach(() => {
  application.stop()
  document.body.replaceChildren()
  document.documentElement.removeAttribute('lang')
})

const connect = async () => {
  application = Application.start()
  application.register('translation-term', TranslationTermController)
  application.register('term-languages', TermLanguagesController)
  await new Promise(resolve => setTimeout(resolve, 0))
}

test('adding a row focuses its input and removing it restores the two-language minimum', async () => {
  const row = `<div class="term-label" data-translation-term-target="row">
    <input><button data-action="translation-term#remove">Remove</button>
  </div>`
  document.body.innerHTML = `<div data-controller="translation-term">
    <div data-translation-term-target="list">${row}${row}</div>
    <template data-translation-term-target="template">${row}</template>
    <button id="add" data-action="translation-term#add">Add</button>
  </div>`
  await connect()
  const buttons = () => Array.from(document.querySelectorAll('.term-label button'))
  expect(buttons().map(button => button.disabled)).toEqual([true, true])
  buttons()[0].dispatchEvent(new MouseEvent('click', { bubbles: true }))
  expect(buttons()).toHaveLength(2)

  document.querySelector('#add').click()
  expect(buttons().map(button => button.disabled)).toEqual([false, false, false])
  const inputs = document.querySelectorAll('input')
  expect(document.activeElement).toBe(inputs[2])
  buttons()[1].click()
  expect(inputs[1].isConnected).toBe(false)
  expect(buttons().map(button => button.disabled)).toEqual([true, true])
})

test.each(['ko', ''])('suggests localized language names with page language "%s"', async lang => {
  document.documentElement.lang = lang
  document.body.innerHTML = '<datalist data-controller="term-languages"><option value="old"></option></datalist>'
  await connect()
  const names = new Intl.DisplayNames(lang || 'en', { type: 'language' })
  for (const code of ['ja', 'fr', 'zh']) {
    expect(document.querySelector(`option[value="${code}"]`).text).toBe(names.of(code))
  }
  expect(document.querySelector('option[value="old"]')).toBeNull()
})
