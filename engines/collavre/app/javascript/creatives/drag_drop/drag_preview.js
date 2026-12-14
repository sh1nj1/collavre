import { attachBundleDragImage } from '../../lib/dnd/bundle_image.js';

function getCreativeText(tree) {
  const content = tree.querySelector('.creative-content, .creative-title-content');
  if (!content) return '';

  // Stop at the first line without cloning large images, tables or child rows.
  const walker = document.createTreeWalker(content, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
  let text = '';
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    if (node.nodeType === Node.TEXT_NODE) {
      text += node.data;
      if (text.trimStart().includes('\n') || text.trimStart().length > 40) break;
      continue;
    }
    if (node.matches('br, table, creative-tree-row')) break;
    if (text.trim() && node.matches('p, div, h1, h2, h3, h4, h5, h6, li, pre, blockquote')) break;
  }
  return text.trim().split('\n', 1)[0].trimEnd();
}

export function attachCreativeDragPreview(event, tree, count) {
  if (!event.dataTransfer.setDragImage) return;
  attachBundleDragImage(event, count, getCreativeText(tree));
}
