import {
  getChildrenContainer,
  ensureChildrenContainer,
  appendBlockToContainer,
  moveBlockBefore,
  moveBlockAfter,
  setRowParent,
  setRowRootState,
  applyLevelDelta,
  setHasChildren,
  setExpanded,
  syncParentHasChildren,
  isDescendantRow,
} from './dom';
import { MOVE_STATUSES, executeMoveCommand } from './move_command';
import { branchShownElsewhere, refreshMovedBranchProgress, refreshMovedRowsProgress } from '../row_progress';
import { expandBranchWithChildren } from '../branch_expansion';
import { creativeTreeController } from '../tree_controller_lookup';
import { restoreTreeEmptyState } from '../../modules/creative_tree_empty_state';
import { listIsFiltered } from '../tree_reload_events';
import { dispatchCreativeTreeUpdated } from '../tree_renderer';
import {
  captureCreativeTreeViewState,
  mergeCreativeTreeViewState,
  restoreCreativeTreeViewState,
} from '../tree_view_state';

export function createMoveContext(draggedState, targetRow, draggedChildren) {
  return {
    draggedRow: draggedState.row,
    draggedChildren,
    originalParentContainer: draggedState.row.parentNode,
    originalNextSibling: draggedChildren ? draggedChildren.nextSibling : draggedState.row.nextSibling,
    originalParentId: draggedState.parentId,
    originalLevel: draggedState.level,
    originalIsRoot: draggedState.isRoot,
    targetRow,
    targetHadContainer: !!getChildrenContainer(targetRow),
    targetPreviousExpanded: targetRow ? targetRow.hasAttribute('expanded') : false,
    targetPreviousHasChildren: targetRow ? targetRow.hasAttribute('has-children') : false,
  };
}

// Whether a move leaves the tree showing what the server will hold, so its
// completion needs no refetch. A branch that is drawn a second time (a linked
// placement) changes in rows this move does not touch.
function leavesTreeRendered(direction, moveContext) {
  const { draggedRow, targetRow } = moveContext;
  const joinedId = targetRow.getAttribute(direction === 'child' ? 'creative-id' : 'parent-id');
  return !branchShownElsewhere(draggedRow.getAttribute('creative-id')) && !branchShownElsewhere(joinedId);
}

// A row dropped into a branch whose children were never fetched is the only
// one on screen there until the branch is read (see reloadBranch).
function joinsUnloadedBranch(direction, targetRow, targetContainer) {
  return direction === 'child' && targetRow.hasAttribute('has-children') && targetContainer?.dataset.loaded !== 'true';
}

// Counts every change a move makes to the rows on screen, and every move the
// server answers. A branch read that started before the latest one may hold
// rows that have since moved again.
let moveGeneration = 0;

function noteMove() {
  moveGeneration += 1;
}

// What the rows that were taken off the screen to be read with a branch looked
// like, kept until that branch has been drawn.
const carriedViews = new WeakMap();

// Which rows are open and checked, where the list is scrolled and what holds
// focus. The server answers with the saved state of a branch, not the one on screen.
function branchView(row, container) {
  return mergeCreativeTreeViewState(captureCreativeTreeViewState(container), carriedViews.get(row));
}

async function restoreBranchView(row, container, view, isCurrent) {
  await Promise.all(Array.from(container.querySelectorAll('creative-tree-row'), (drawn) => drawn.updateComplete));
  await restoreCreativeTreeViewState(container, view, { isCurrent });
  if (isCurrent()) carriedViews.delete(row);
}

// Redraws one branch from the server and leaves every row outside it alone.
// The whole list is refetched only when the branch cannot be read.
export function reloadBranch(row) {
  const container = getChildrenContainer(row);
  const controller = creativeTreeController();
  const defer = () => controller?.deferBranchReload(row, reloadBranch);
  if (defer()) return Promise.resolve(false);

  // Discard a response that raced an edit (the controller will retry it) or
  // another move (read again below).
  const generation = moveGeneration;
  let discarded = null;
  const isCurrent = () => {
    if (defer()) discarded = 'deferred';
    else if (generation !== moveGeneration) discarded = 'outdated';
    return !discarded;
  };
  const readable = Boolean(container?.dataset.loadUrl);
  const view = readable ? branchView(row, container) : null;
  if (readable) container.dataset.loaded = 'false';
  const reading = readable && expandBranchWithChildren(row, container, { isCurrent });
  // The read is under way, so an expansion that notices the branch must not start its own.
  if (readable) container.dataset.loaded = 'true';
  return Promise.resolve(reading).then(async (shown) => {
    if (shown) await restoreBranchView(row, container, view, isCurrent);
    if (discarded === 'outdated') return document.contains(row) ? reloadBranch(row) : false;
    if (!shown && !discarded) document.dispatchEvent(new CustomEvent('creative-sync:refetch'));
    return shown;
  });
}

export function applyMove({
  direction,
  targetRow,
  draggedState,
  draggedChildren,
  moveContext,
}) {
  const targetLevel = Number(targetRow.getAttribute('level') || targetRow.level || 1);
  let newParentId;
  let newLevel;
  let targetContainer = direction === 'child' ? getChildrenContainer(targetRow) : null;
  noteMove();
  moveContext.rendered = leavesTreeRendered(direction, moveContext);
  moveContext.unloadedBranch = joinsUnloadedBranch(direction, targetRow, targetContainer);

  if (direction === 'child') {
    targetContainer = targetContainer || ensureChildrenContainer(targetRow);
    moveContext.targetContainerCreated = !moveContext.targetHadContainer && !!targetContainer;
    newParentId = targetRow.getAttribute('creative-id');
    newLevel = targetLevel + 1;
    appendBlockToContainer(draggedState.row, draggedChildren, targetContainer);
    setHasChildren(targetRow, true);
    setExpanded(targetRow, true, targetContainer);
  } else if (direction === 'up') {
    newParentId = targetRow.getAttribute('parent-id') || null;
    newLevel = targetLevel;
    moveBlockBefore(draggedState.row, draggedChildren, targetRow);
  } else {
    newParentId = targetRow.getAttribute('parent-id') || null;
    newLevel = targetLevel;
    moveBlockAfter(draggedState.row, draggedChildren, targetRow);
  }

  const levelDelta = newLevel - draggedState.level;
  if (levelDelta !== 0) applyLevelDelta(draggedState.row, levelDelta);

  setRowParent(draggedState.row, newParentId);
  setRowRootState(draggedState.row, !newParentId);

  syncParentHasChildren(draggedState.parentId);
  syncParentHasChildren(newParentId);

  return { newParentId, newLevel };
}

function rowIn(tree, id) {
  return id ? tree.querySelector(`creative-tree-row[creative-id="${id}"]`) : null;
}

// The shared inline editor, and a save still on its way, live inside the row
// they belong to. Taking that row out of the list would take the draft with it.
const EDIT_SELECTOR = '#inline-edit-form-element, .creative-tree[data-save-state]';

function holdsEdit(row) {
  return [row, getChildrenContainer(row)].some((node) => node?.querySelector(EDIT_SELECTOR));
}

function removeBlock(tree, row) {
  noteMove();
  const parentId = row.getAttribute('parent-id');
  getChildrenContainer(row)?.remove();
  row.remove();
  syncParentHasChildren(parentId);
  if (!tree.querySelector('creative-tree-row')) restoreTreeEmptyState(tree);
}

// Where a committed move lands in the list. A drop onto the creative the page
// is opened on joins the end of the list, next to its last row.
function destinationFor(tree, movedRows, targetId, direction) {
  const targetRow = rowIn(tree, targetId);
  if (targetRow) {
    const parentId = direction === 'child' ? targetId : targetRow.getAttribute('parent-id');
    return { anchor: targetRow, direction, parentId, parentRow: direction === 'child' ? targetRow : rowIn(tree, parentId) };
  }
  const title = document.querySelector('creative-tree-row[is-title]');
  if (direction !== 'child' || title?.getAttribute('creative-id') !== targetId) return null;
  const last = Array.from(tree.querySelectorAll(':scope > creative-tree-row')).filter((row) => !movedRows.includes(row)).pop();
  return { anchor: last || null, direction: 'down', parentId: targetId, parentRow: null };
}

function placeRows(rows, destination) {
  let { anchor } = destination;
  const unloaded = joinsUnloadedBranch(destination.direction, anchor, getChildrenContainer(anchor));
  rows.forEach((row) => {
    const draggedState = { row, parentId: row.getAttribute('parent-id'), level: Number(row.getAttribute('level')) };
    const draggedChildren = getChildrenContainer(row);
    const moveContext = createMoveContext(draggedState, anchor, draggedChildren);
    applyMove({ direction: destination.direction, targetRow: anchor, draggedState, draggedChildren, moveContext });
    // Every row follows the one before it, which keeps the selection order.
    if (destination.direction === 'down') anchor = row;
  });
  if (unloaded) reloadBranch(destination.anchor);
}

function selectionIsNested(rows, targetRow) {
  return rows.some((row) => (
    row === targetRow || (targetRow && isDescendantRow(row, targetRow)) ||
    rows.some((other) => other !== row && isDescendantRow(other, row))
  ));
}

// Changes the rows on screen to match a move that landed. Returns false when
// they cannot say where the rows went, or when a row that has to leave the
// list holds the editor: the list's own reload waits for the edit to finish.
function drawMove(tree, rows, destination, someNeverDrawn) {
  if ((!destination || someNeverDrawn) && rows.some(holdsEdit)) return false;
  if (!destination) {
    // The rows left the part of the tree this list shows.
    rows.forEach((row) => removeBlock(tree, row));
    return true;
  }
  if (someNeverDrawn) {
    // Rows that were never drawn can only come from the branch they joined.
    if (!getChildrenContainer(destination.parentRow)?.dataset.loadUrl) return false;
    carriedViews.set(destination.parentRow, captureCreativeTreeViewState(tree));
    rows.forEach((row) => removeBlock(tree, row));
    reloadBranch(destination.parentRow);
    return true;
  }
  if (!destination.anchor) return false;
  placeRows(rows, destination);
  return true;
}

function drawnTwice(ids) {
  return ids.some((id) => id && branchShownElsewhere(id));
}

// The parents a landed move left and joined, once the rows on screen show it.
function drawCommittedMove(tree, movedIds, target, direction) {
  const rows = movedIds.map((id) => rowIn(tree, id)).filter(Boolean);
  const fromParentIds = rows.map((row) => row.getAttribute('parent-id'));
  const destination = destinationFor(tree, rows, target, direction);
  const joinedId = direction === 'child' ? target : destination?.parentId;
  if (drawnTwice([...movedIds, ...fromParentIds, joinedId]) || selectionIsNested(rows, rowIn(tree, target))) return null;
  if (!drawMove(tree, rows, destination, rows.length < movedIds.length)) return null;
  return { fromParentIds, toParentId: destination?.parentId };
}

// Draws a move the server already holds, for the paths that do not move the
// row as it is dropped: the workspace tree, the move dialog, another window and
// a multi-row drag. Only the rows that moved and the branch they joined change.
// Returns false when the list cannot show the result from what it has, which
// leaves the caller to refetch it: a filtered list, a branch drawn twice, and
// rows that were never drawn joining a place that cannot be read on its own.
export function renderCommittedMove(ids, targetId, direction, { ancestorIds = [] } = {}) {
  const tree = document.getElementById('creatives');
  if (tree?.dataset.loaded !== 'true' || listIsFiltered()) return false;

  const movedIds = [].concat(ids).map(String);
  // Moving the creative the page is opened on changes none of the rows under it.
  const openId = document.querySelector('creative-tree-row[is-title]')?.getAttribute('creative-id');
  if (movedIds.includes(openId)) return movedIds.length === 1 && !branchShownElsewhere(openId);

  const parents = drawCommittedMove(tree, movedIds, String(targetId), direction);
  if (!parents) return false;
  refreshMovedRowsProgress({ ...parents, ancestorIds });
  dispatchCreativeTreeUpdated(tree);
  return true;
}

// Whether the list already shows a drop that landed, so it need not refetch.
// A row that was not moved as it was dropped (a multi-row drag, or one that
// started in the workspace tree or another window) is drawn here.
export function landedInPlace(moveContext, result, { mode, targetCreativeId, direction }) {
  if (!result.ok) return false;
  if (moveContext) return Boolean(moveContext.rendered);
  return mode === 'move' && renderCommittedMove(result.succeededIds, targetCreativeId, direction, result);
}

export function revertMove(context, attemptedParentId) {
  const {
    draggedRow,
    draggedChildren,
    originalParentContainer,
    originalNextSibling,
    originalParentId,
    originalLevel,
    originalIsRoot,
    targetRow,
    targetHadContainer,
    targetPreviousExpanded,
    targetPreviousHasChildren,
    targetContainerCreated,
  } = context;

  noteMove();
  if (originalNextSibling) {
    originalParentContainer.insertBefore(draggedRow, originalNextSibling);
    if (draggedChildren) originalParentContainer.insertBefore(draggedChildren, originalNextSibling);
  } else {
    originalParentContainer.appendChild(draggedRow);
    if (draggedChildren) originalParentContainer.appendChild(draggedChildren);
  }

  const currentLevel = Number(draggedRow.getAttribute('level') || draggedRow.level || 1);
  const delta = originalLevel - currentLevel;
  if (delta !== 0) applyLevelDelta(draggedRow, delta);

  setRowParent(draggedRow, originalParentId);
  setRowRootState(draggedRow, originalIsRoot);

  if (targetRow) {
    if (targetContainerCreated) {
      const container = getChildrenContainer(targetRow);
      if (container) container.remove();
    }
    setHasChildren(targetRow, targetPreviousHasChildren);
    const targetContainer = getChildrenContainer(targetRow);
    setExpanded(targetRow, targetPreviousExpanded, targetContainer);
  }

  syncParentHasChildren(originalParentId);
  syncParentHasChildren(attemptedParentId);
}

/**
 * Right-hand tree adapter: run a move command with optimistic-DOM recovery.
 *
 * The creative tree moves the row the instant the pointer is released, so the
 * DOM is ahead of the server for the length of one request. Anything short of
 * an outright success has to be undone — a `partial` link result included,
 * since a half-applied move on screen is a lie either way.
 *
 * Recovery lives here, not in `move_command.js`: the command is DOM-free by
 * contract so the left workspace tree and the keyboard move menu can reuse it
 * with their own (or no) repaint strategy. Pass `moveContext: null` when there
 * was no optimistic move to undo and this becomes a plain command runner.
 *
 * @param {object} options
 * @param {object} options.command move command (or plain intent) to execute
 * @param {object|null} [options.moveContext] context from {@link createMoveContext}
 * @param {string|null} [options.attemptedParentId] parent the row was moved into
 * @param {Function} [options.execute] command runner, injectable for tests
 * @param {object} [options.api] API overrides forwarded to the command runner
 * @returns {Promise<object>} the move result; rejects only for an invalid command
 */
export function runMoveWithDomRecovery({
  command,
  moveContext = null,
  attemptedParentId = null,
  execute = executeMoveCommand,
  api,
} = {}) {
  const recoverDom = () => {
    if (moveContext) revertMove(moveContext, attemptedParentId);
  };

  let running;
  try {
    running = Promise.resolve(execute(command, { api }));
  } catch (error) {
    // A synchronous throw from a non-async `execute` still leaves the row in
    // the wrong place.
    recoverDom();
    return Promise.reject(error);
  }

  return running.then(
    (result) => {
      if (!result || result.status !== MOVE_STATUSES.SUCCESS) recoverDom();
      // A move the list keeps as rendered gets no refetch, so the progress of
      // the branches it left and joined is brought up to date here.
      else if (moveContext?.rendered) {
        // The server now holds this move, so a read that left before it is out of date.
        noteMove();
        refreshMovedBranchProgress(moveContext.originalParentId, attemptedParentId);
        if (moveContext.unloadedBranch) reloadBranch(moveContext.targetRow);
      }
      return result;
    },
    (error) => {
      recoverDom();
      throw error;
    }
  );
}
