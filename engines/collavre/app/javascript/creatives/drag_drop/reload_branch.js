import { getChildrenContainer } from './dom';
import { expandBranchWithChildren } from '../branch_expansion';
import { creativeTreeController } from '../tree_controller_lookup';
import { branchView, carryView, forgetView, restoreBranchView } from './branch_view';

// Counts every change a move makes to the rows on screen, and every move the
// server answers. A branch read that started before the latest one may hold
// rows that have since moved again.
let moveGeneration = 0;

export function noteMove() {
  moveGeneration += 1;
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
  // A read that is discarded and started again still knows what was on screen.
  if (readable) carryView(row, view);
  if (readable) container.dataset.loaded = 'false';
  const reading = readable && expandBranchWithChildren(row, container, { isCurrent });
  // The read is under way, so an expansion that notices the branch must not start its own.
  if (readable) container.dataset.loaded = 'true';
  return Promise.resolve(reading).then(async (shown) => {
    if (shown) await restoreBranchView(row, container, view, isCurrent);
    if (discarded === 'outdated') return document.contains(row) ? reloadBranch(row) : false;
    if (!shown && !discarded) {
      forgetView(row);
      document.dispatchEvent(new CustomEvent('creative-sync:refetch'));
    }
    return shown;
  });
}
