// Looks `window.Stimulus` up on each call rather than using a module-level
// `application`, which is captured at import time and so is undefined whenever
// this module is loaded before the host app starts Stimulus. The archive handler
// resolves its controller the same way.
export function creativeTreeController() {
  const container = document.getElementById('creatives');
  if (!container) return null;
  return window.Stimulus?.getControllerForElementAndIdentifier?.(container, 'creatives--tree') || null;
}

// Keep the original controller until the mutation settles, even if the row detaches.
export function holdCreativeTreeReload() {
  const controller = creativeTreeController();
  if (typeof controller?.beginReloadHold !== 'function' ||
      typeof controller?.endReloadHold !== 'function') return function () {};
  controller.beginReloadHold();
  return function () { controller.endReloadHold(); };
}
