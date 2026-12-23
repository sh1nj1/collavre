/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import ShareInviteController from '../share_invite_controller'

const originalFetch = global.fetch
let controller, email, submit

beforeEach(() => {
  email = document.createElement('input')
  submit = document.createElement('button')
  submit.textContent = 'Share'
  Object.assign(submit.dataset, { share: 'Share', invite: 'Invite' })
  controller = Object.create(ShareInviteController.prototype)
  Object.defineProperties(controller, { emailTarget: { value: email }, submitTarget: { value: submit } })
})
afterEach(() => { global.fetch = originalFetch })

const answer = exists => ({ ok: true, json: async () => ({ exists }) })

test('names the button after whether the user exists', async () => {
  email.value = 'new@example.com'
  global.fetch = jest.fn().mockResolvedValue(answer(false))
  await controller.check()
  expect(submit.textContent).toBe('Invite')
})

test.each([
  ['an error answer', () => Promise.resolve({ ok: false, json: async () => ({ error: 'boom' }) })],
  ['a network failure', () => Promise.reject(new Error('offline'))],
])('%s leaves the button as it is', async (_label, response) => {
  const log = jest.spyOn(console, 'error').mockImplementation(() => {})
  email.value = 'known@example.com'
  global.fetch = jest.fn(response)
  await controller.check()
  await new Promise(resolve => setTimeout(resolve, 0))
  expect(submit.textContent).toBe('Share')
  log.mockRestore()
})

test('an answer for an earlier address is ignored', async () => {
  let answerFirst
  global.fetch = jest.fn().mockReturnValueOnce(new Promise(resolve => { answerFirst = resolve })).mockResolvedValueOnce(answer(true))
  email.value = 'new@example.com'
  const first = controller.check()
  email.value = 'known@example.com'
  await controller.check()
  answerFirst(answer(false))
  await first
  await new Promise(resolve => setTimeout(resolve, 0))
  expect(submit.textContent).toBe('Share')
})
