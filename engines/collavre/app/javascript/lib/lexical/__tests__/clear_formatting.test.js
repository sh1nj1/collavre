/** @jest-environment jsdom */
import {
  createEditor, $getRoot, $createParagraphNode, $createTextNode, $setSelection,
} from 'lexical'
import { $createHeadingNode, $createQuoteNode, HeadingNode, QuoteNode } from '@lexical/rich-text'
import { $createCodeNode, CodeNode } from '@lexical/code'
import { $createListNode, $createListItemNode, ListNode, ListItemNode } from '@lexical/list'
import { $clearFormatting } from '../clear_formatting'

function update(callback) {
  const editor = createEditor({
    nodes: [HeadingNode, QuoteNode, CodeNode, ListNode, ListItemNode],
    onError: error => { throw error },
  })
  editor.update(callback, { discrete: true })
}

test('without a range the toolbar keeps its colors', () => {
  update(() => {
    $setSelection(null)
    expect($clearFormatting()).toBe(false)
  })
})

test.each([
  ['heading', () => $createHeadingNode('h2')],
  ['quote', () => $createQuoteNode()],
  ['paragraph', () => $createParagraphNode()],
])('clears selected styles inside a %s while preserving surrounding text', (_name, makeBlock) => {
  update(() => {
    const text = $createTextNode('before middle after').toggleFormat('bold').setStyle('color: red')
    $getRoot().append(makeBlock().append(text))
    text.select(7, 13)
    expect($clearFormatting()).toBe(true)
    const block = $getRoot().getFirstChild()
    expect(block.getType()).toBe('paragraph')
    expect(block.getTextContent()).toBe('before middle after')
    expect(block.getChildren().map(n => n.hasFormat('bold'))).toEqual([true, false, true])
    expect(block.getChildren()[1].getStyle()).toBe('')
  })
})

test('keeps every code line, including an empty line', () => {
  update(() => {
    const text = $createTextNode('one\n\nthree')
    $getRoot().append($createCodeNode().append(text))
    text.select(0, text.getTextContentSize())
    $clearFormatting()
    expect($getRoot().getChildren().map(p => [p.getType(), p.getTextContent()]))
      .toEqual([['paragraph', 'one'], ['paragraph', ''], ['paragraph', 'three']])
  })
})

test('converts list items in order and flattens nested lists', () => {
  update(() => {
    const first = $createTextNode('one')
    const nested = $createListNode('bullet').append($createListItemNode().append($createTextNode('two')))
    const list = $createListNode('bullet').append(
      $createListItemNode().append(first), $createListItemNode().append(nested)
    )
    $getRoot().append(list)
    first.select(0, 3)
    $clearFormatting()
    expect($getRoot().getChildren().map(p => [p.getType(), p.getTextContent()]))
      .toEqual([['paragraph', 'one'], ['paragraph', 'two']])
  })
})
