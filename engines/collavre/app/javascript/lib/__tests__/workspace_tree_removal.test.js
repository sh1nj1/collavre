/**
 * @jest-environment jsdom
 */

import { jest } from '@jest/globals'
import { announceFrameDelete, branchSpacer, removeDestroyedSubtrees, withoutDestroyed } from '../workspace_tree_removal'

describe('workspace_tree_removal', () => {
  const fakeController = () => {
    const treeTarget = document.createElement('nav')
    treeTarget.innerHTML = `
      <ul><li class="creative-workspace-tree-item" data-creative-id="1">
        <ul><li class="creative-workspace-tree-item" data-creative-id="2"></li></ul>
      </li></ul>`
    document.body.replaceChildren(treeTarget)
    return {
      treeTarget,
      nodesData: undefined,
      expandedCreativeIds: new Set(['1']),
      committedExpandedCreativeIds: new Set(['1']),
      pendingDropDestinationIds: new Set(),
      collapseEmptyBranch: jest.fn(),
      showStatus: jest.fn(),
      emptyTextValue: 'Empty',
    }
  }

  test('builds a hidden branch spacer', () => {
    const spacer = branchSpacer()
    expect(spacer.className).toBe('creative-workspace-tree-branch-spacer')
    expect(spacer.getAttribute('aria-hidden')).toBe('true')
  })

  test.each([
    ['no event', undefined],
    ['another event type', { type: 'workspace-tree:invalidate', detail: { removesSubtree: true } }],
    ['a delete without the flag', { type: 'creative-destroyed', detail: { creativeIds: ['2'] } }],
    ['a delete without detail', { type: 'creative-destroyed' }],
  ])('leaves %s to the refetch', (_label, event) => {
    expect(removeDestroyedSubtrees(fakeController(), event)).toBe(false)
  })

  test('prunes nested tree data, leaving leaves without a children list as they are', () => {
    const controller = fakeController()
    controller.nodesData = [{ id: 1, children: [{ id: 2 }, { id: 3 }] }]
    removeDestroyedSubtrees(controller, { type: 'creative-destroyed', detail: { creativeIds: ['2'], removesSubtree: true } })
    expect(controller.nodesData).toEqual([{ id: 1, children: [{ id: 3 }] }])
  })

  test('accepts a flagged delete without ids and before any tree data arrived', () => {
    const controller = fakeController()
    expect(removeDestroyedSubtrees(controller, { type: 'creative-destroyed', detail: { removesSubtree: true } })).toBe(true)
    expect(controller.treeTarget.querySelectorAll('.creative-workspace-tree-item')).toHaveLength(2)
  })

  test('removes a parent together with the child listed after it', () => {
    const controller = fakeController()
    removeDestroyedSubtrees(controller, { type: 'creative-destroyed', detail: { creativeIds: ['1', '2'], removesSubtree: true } })

    expect(controller.treeTarget.querySelector('.creative-workspace-tree-item')).toBeNull()
    expect(controller.nodesData).toEqual([])
    expect(controller.showStatus).toHaveBeenCalledWith('Empty')
    expect(controller.collapseEmptyBranch).not.toHaveBeenCalled()
  })

  test('forgets only the expansion of the listed creatives', () => {
    const controller = fakeController()
    // '2' is shown under link shell '1' but belongs to the surviving origin.
    controller.expandedCreativeIds.add('2')
    controller.pendingDropDestinationIds.add('1')
    removeDestroyedSubtrees(controller, { type: 'creative-destroyed', detail: { creativeIds: ['1'], removesSubtree: true } })
    expect([...controller.expandedCreativeIds]).toEqual(['2'])
    expect(controller.committedExpandedCreativeIds.size).toBe(0)
    expect(controller.pendingDropDestinationIds.size).toBe(0)
  })

  test('filters destroyed creatives out of a tree payload at any depth', () => {
    const tree = [{ id: 1, children: [{ id: 2 }, { id: 3, children: [{ id: 4 }] }] }, { id: 5 }]
    expect(withoutDestroyed({ destroyedCreativeIds: new Set(['4', '5']) }, tree))
      .toEqual([{ id: 1, children: [{ id: 2 }, { id: 3, children: [] }] }])
    expect(withoutDestroyed({ destroyedCreativeIds: new Set() }, tree)).toBe(tree)
    expect(withoutDestroyed({}, tree)).toBe(tree)
    expect(withoutDestroyed({ destroyedCreativeIds: new Set(['1']) }, undefined)).toEqual([])
  })

  test('drops the pending root in place while its descendants are being deleted', () => {
    const frame = document.createElement('turbo-frame')
    frame.innerHTML = '<div data-pending-subtree-id="2"></div>'
    const controller = fakeController()
    document.addEventListener('creative-destroyed', event => {
      expect(removeDestroyedSubtrees(controller, event)).toBe(true)
    }, { once: true })
    announceFrameDelete({ target: frame })
    expect(controller.treeTarget.querySelector('[data-creative-id="2"]')).toBeNull()
    expect(controller.treeTarget.querySelector('[data-creative-id="1"]')).toBeTruthy()
  })

  test('asks for a refetch when the delete was too large to list', () => {
    const frame = document.createElement('turbo-frame')
    frame.innerHTML = '<template data-destroyed-creative-ids="refresh"></template>'
    const invalidate = jest.fn()
    const destroyed = jest.fn()
    document.addEventListener('workspace-tree:invalidate', invalidate)
    document.addEventListener('creative-destroyed', destroyed)
    announceFrameDelete({ target: frame })
    expect(invalidate).toHaveBeenCalledTimes(1)
    expect(destroyed).not.toHaveBeenCalled()
    expect(frame.querySelector('template')).toBeNull()
    document.removeEventListener('workspace-tree:invalidate', invalidate)
    document.removeEventListener('creative-destroyed', destroyed)
  })

  test('ignores a frame load without a target', () => {
    const listener = jest.fn()
    document.addEventListener('creative-destroyed', listener)
    announceFrameDelete({})
    expect(listener).not.toHaveBeenCalled()
    document.removeEventListener('creative-destroyed', listener)
  })
})

test('a failed job cannot hide the redirected row or cancel its retry', async () => {
  const { finishDelete, visibleNodes } = await import('../subtree_deletion')
  const frame = document.createElement('turbo-frame')
  frame.innerHTML = '<div data-pending-subtree-id="7" data-pending-subtree-job="first"></div>'
  const tree = frame.firstChild
  const failure = { id: 7, ids: [], job_id: 'first' }
  finishDelete(failure)
  const destroyed = jest.fn()
  document.addEventListener('creative-destroyed', destroyed)
  announceFrameDelete({ target: frame })
  expect(destroyed).not.toHaveBeenCalled()
  expect(tree.dataset.pendingSubtreeId).toBeUndefined()
  tree.dataset.pendingSubtreeId = '7'
  tree.dataset.pendingSubtreeJob = 'second'
  announceFrameDelete({ target: frame })
  expect(destroyed).toHaveBeenCalledTimes(1)
  expect(finishDelete(failure)).toBe(false)
  expect(visibleNodes(frame, [{ id: 7 }])).toEqual([])
  finishDelete({ id: 7, ids: [7], job_id: 'second' })
  document.removeEventListener('creative-destroyed', destroyed)
})

test('a completed job updates the redirected frame without expanding an empty parent', async () => {
  const { finishDelete } = await import('../subtree_deletion')
  const { expandFramePath } = await import('../workspace_tree_removal')
  const frame = document.createElement('turbo-frame')
  frame.innerHTML = '<div data-pending-subtree-id="8" data-pending-subtree-job="done"></div>'
  const controller = { findWorkspaceItem: () => ({ dataset: { hasChildren: 'false' } }) }
  expect(expandFramePath(controller, frame, '1', ['1'])).toBe(false)
  const result = { id: 8, ids: [8], job_id: 'done', ancestors: [{ id: 1, progress: 1 }] }
  finishDelete(result)
  const completed = jest.fn()
  document.addEventListener('creative-subtree:completed', completed, { once: true })
  announceFrameDelete({ target: frame })
  expect(completed.mock.calls[0][0].detail.ancestors).toEqual(result.ancestors)
})

test('failed deletion releases the sidebar filter for just that creative', () => {
  const controller = { destroyedCreativeIds: new Set(['1', '2']) }
  expect(removeDestroyedSubtrees(controller, { detail: { failedSubtreeId: '1' } })).toBe(false)
  expect([...controller.destroyedCreativeIds]).toEqual(['2'])
})
