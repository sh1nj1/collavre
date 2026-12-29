/** @jest-environment jsdom */

import { advanceTreePage, nextTreeRequest } from '../tree_pagination'

test('global search resumes nested paths before their parent and the next root', () => {
  const tree = document.createElement('div')
  tree.innerHTML = '<div id="creative-children-3" data-load-url="/creatives/3/children?max_progress=0.99"></div>'
  const pagination = { has_more: true, branches: [{ id: 3 }], next_cursor: '5,9' }
  const current = '/creatives.json?max_progress=0.99'
  const { url } = nextTreeRequest(tree, current, pagination)
  expect(url).toBe('/creatives/3/children?max_progress=0.99&tree_root_id=')
  advanceTreePage(pagination, { next_cursor: '1,4', branches: [{ id: 4 }, { id: 5 }] })
  expect(pagination.branches).toEqual([{ id: 4 }, { id: 5 }, { id: 3, next_cursor: '1,4' }])
  advanceTreePage(pagination, {})
  advanceTreePage(pagination, {})
  expect(nextTreeRequest(tree, current, pagination).url).toContain('cursor=1%2C4')
  advanceTreePage(pagination, {})
  expect(nextTreeRequest(tree, current, pagination).url).toBe('/creatives.json?max_progress=0.99&cursor=5%2C9')
})
