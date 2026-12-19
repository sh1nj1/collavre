import { draftAction } from '../submitted_draft_policy'

const initial = {
  editing: false, borrowed: false, stashed: false, hasKey: true,
  sameChat: true, localChange: false, storageChange: false,
}

test.each([
  ['unchanged submission', {}, 'clear'],
  ['edited message', { editing: true, localChange: true }, 'restore'],
  ['borrowed composer', { borrowed: true, localChange: true }, 'restore'],
  ['stashed command', { stashed: true }, 'leave'],
  ['missing key', { hasKey: false, sameChat: false }, 'leave'],
  ['local typing', { localChange: true }, 'keep'],
  ['local typing and another tab', { localChange: true, storageChange: true }, 'keep'],
  ['another tab', { storageChange: true }, 'restore'],
  ['switched chat', { sameChat: false }, 'clear'],
  ['switched with local edits', { sameChat: false, localChange: true }, 'leave'],
  ['switched with remote edits', { sameChat: false, storageChange: true }, 'leave'],
])('%s', (_name, changes, expected) => {
  expect(draftAction({ ...initial, ...changes })).toBe(expected)
})
