import { MAX_EXPANDED_BRANCHES, trimExpandedBranches } from '../workspace_expansion'

const path = Array.from({ length: MAX_EXPANDED_BRANCHES }, (_, i) => i + 1)

test('evicts unrelated branches in insertion order and clears their pending destinations', () => {
  const expanded = new Set([...path.slice(0, -1).map(String), 'old', 'new'])
  const pending = new Set(['old', 'new'])
  trimExpandedBranches(expanded, pending, path)
  expect(expanded.has('old')).toBe(false)
  expect(pending).toEqual(new Set(['new']))
  expect(expanded.size).toBe(MAX_EXPANDED_BRANCHES)
})

test('trims the deepest expanded branch while preserving the root and absent destinations', () => {
  const expanded = new Set(['leaf', ...path.map(String)])
  const pending = new Set(['leaf', 'missing'])
  trimExpandedBranches(expanded, pending, [...path, 'leaf', 'missing'])
  expect([...expanded]).toEqual(path.map(String))
  expect(pending).toEqual(new Set(['missing']))
  trimExpandedBranches(expanded, pending, [])
  expect([...expanded]).toEqual(path.map(String))
})
