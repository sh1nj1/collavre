import {
  captureCreativeTreeViewState,
  mergeCreativeTreeViewState,
  restoreCreativeTreeViewState,
} from '../tree_view_state';
import { captureCronMessageDrafts, restoreCronMessageDrafts } from '../../controllers/comments/topics/cron_message_drafts';

// What a branch looked like before it was read, kept until it has been drawn
// again. Rows taken off the screen to be read with the branch are kept here too.
const carriedViews = new WeakMap();

export function carryView(row, view) {
  carriedViews.set(row, view);
}

export function forgetView(row) {
  carriedViews.delete(row);
}

// Which rows are open and checked, where the list is scrolled, what holds focus
// and which cron messages are being typed. The server answers with the saved
// state of a branch, not the one on screen.
export function captureView(element) {
  return { tree: captureCreativeTreeViewState(element), drafts: captureCronMessageDrafts(element) };
}

// What is on screen now wins over what was kept from an earlier read.
export function branchView(row, container) {
  const current = captureView(container);
  const carried = carriedViews.get(row);
  if (!carried) return current;
  return {
    tree: mergeCreativeTreeViewState(current.tree, carried.tree),
    drafts: new Map([...carried.drafts, ...current.drafts]),
  };
}

function rowsDrawn(container) {
  return Promise.all(Array.from(container.querySelectorAll('creative-tree-row'), (drawn) => drawn.updateComplete));
}

// A draft is put back once, so typing that follows is not overwritten when
// the rows of a branch opened later get theirs.
function restoreDrafts(container, drafts) {
  restoreCronMessageDrafts(container, drafts);
  container.querySelectorAll('[data-cron-key]').forEach((task) => drafts.delete(task.dataset.cronKey));
}

export async function restoreBranchView(row, container, view, isCurrent) {
  await rowsDrawn(container);
  restoreDrafts(container, view.drafts);
  await restoreCreativeTreeViewState(container, view.tree, { isCurrent });
  if (!isCurrent()) return;
  await rowsDrawn(container);
  restoreDrafts(container, view.drafts);
  carriedViews.delete(row);
}
