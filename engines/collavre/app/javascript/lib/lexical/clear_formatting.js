// @ts-check
import { $createParagraphNode, $createTextNode, $getSelection, $isRangeSelection, $isTextNode } from 'lexical'
import { $isHeadingNode, $isQuoteNode } from '@lexical/rich-text'
import { $isCodeNode } from '@lexical/code'
import { $isListItemNode, $isListNode } from '@lexical/list'

/** Run inside editor.update(). Return false when the toolbar should keep its current colors. */
export function $clearFormatting() {
  const selection = $getSelection()
  if (!$isRangeSelection(selection)) return false

  for (const node of selection.extract()) {
    if ($isTextNode(node)) {
      node.setFormat(0)
      node.setStyle('')
    }
  }

  const visited = new Set()
  for (const node of selection.getNodes()) {
    const block = node.getTopLevelElement()
    if (!block || visited.has(block.getKey())) continue
    visited.add(block.getKey())
    $clearBlock(block)
  }
  return true
}

/** @param {import('lexical').LexicalNode} block */
function $clearBlock(block) {
  if ($isHeadingNode(block) || $isQuoteNode(block)) {
    const paragraph = $createParagraphNode()
    paragraph.append(...block.getChildren())
    block.replace(paragraph)
  } else if ($isCodeNode(block)) {
    const lines = block.getTextContent().split('\n')
    $replaceWithParagraphs(block, lines.map(line => $createParagraphNode().append($createTextNode(line))))
  } else if ($isListNode(block)) {
    $replaceWithParagraphs(block, block.getChildren().map($listParagraph))
  }
}

/** @param {import('lexical').LexicalNode} item */
function $listParagraph(item) {
  const paragraph = $createParagraphNode()
  if (!$isListItemNode(item)) return paragraph.append($createTextNode(item.getTextContent()))
  for (const child of item.getChildren()) {
    paragraph.append($isListNode(child) ? $createTextNode(child.getTextContent()) : child)
  }
  return paragraph
}

/**
 * @param {import('lexical').LexicalNode} block
 * @param {import('lexical').ParagraphNode[]} paragraphs
 */
function $replaceWithParagraphs(block, [first, ...rest]) {
  if (!first) return
  const backward = $getSelection()?.isBackward()
  block.replace(first)
  let previous = first
  for (const paragraph of rest) {
    previous.insertAfter(paragraph)
    previous = paragraph
  }

  // Code lines and flattened nested lists have new text nodes. Lexical
  // rejects an update if either endpoint still points at a detached node.
  const selection = $getSelection()
  if (!$isRangeSelection(selection)) return
  const start = backward ? selection.focus : selection.anchor
  const end = backward ? selection.anchor : selection.focus
  if (!start.getNode().isAttached()) start.set(first.getKey(), 0, 'element')
  if (!end.getNode().isAttached()) end.set(previous.getKey(), previous.getChildrenSize(), 'element')
}
