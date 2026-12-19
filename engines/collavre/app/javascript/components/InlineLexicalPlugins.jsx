import { useEffect, useRef } from "react"
import { createLinkMatcherWithRegExp } from "@lexical/react/LexicalAutoLinkPlugin"
import { CodeNode, $isCodeNode, registerCodeHighlighting } from "@lexical/code"
import { $createParagraphNode, $getRoot, $isElementNode, $isLineBreakNode, $isTextNode } from "lexical"
import { $generateNodesFromDOM } from "@lexical/html"
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"
import { syncLexicalStyleAttributes } from "../lib/lexical/style_attributes"
import { normalizeColoredContainers } from "../lib/lexical/color_import"
import { ensureTrailingParagraph, registerTrailingParagraph } from "../lib/lexical/trailing_paragraph"
import { splitBlankLineParagraphs } from "../lib/lexical/markdown_serialize"
import { CODE_TOKEN_THEME } from "../lib/editor/code_token_theme"
import {
  detectCodeLanguage,
  normalizeFenceLang,
  bridgeCodeFenceLanguages,
  markLanguageResolved,
  isLanguageResolved,
  clearLanguageResolved
} from "../lib/editor/code_languages"

export const URL_MATCHERS = [
  createLinkMatcherWithRegExp(/https?:\/\/[^\s<]+/gi, (text) => text)
]

export const theme = {
  paragraph: "lexical-paragraph",
  quote: "lexical-quote",
  heading: {
    h1: "lexical-heading-h1",
    h2: "lexical-heading-h2",
    h3: "lexical-heading-h3"
  },
  list: {
    ul: "lexical-list-ul",
    ol: "lexical-list-ol",
    listitem: "lexical-list-item",
    // Tag the wrapper <li> that only holds a nested list so its bullet marker
    // can be hidden — without this Lexical reuses the plain item class and the
    // empty wrapper renders a stray bullet above the indented sub-list.
    nested: { listitem: "lexical-nested-list-item" }
  },
  code: "lexical-code-block",
  codeHighlight: CODE_TOKEN_THEME,
  link: "lexical-link",
  text: {
    bold: "lexical-text-bold",
    italic: "lexical-text-italic",
    underline: "lexical-text-underline",
    strikethrough: "lexical-text-strike",
    code: "lexical-text-code"
  },
  table: "lexical-table",
  tableScrollableWrapper: "lexical-table-wrapper",
  tableRow: "lexical-table-row",
  tableCell: "lexical-table-cell",
  tableCellHeader: "lexical-table-cell-header",
  tableSelected: "lexical-table-selected",
  tableSelection: "lexical-table-selection",
  tableAddRows: "lexical-table-add-rows",
  tableAddColumns: "lexical-table-add-columns",
  tableDeleteRows: "lexical-table-delete-rows",
  tableDeleteColumns: "lexical-table-delete-columns"
}

export function Placeholder({ text }) {
  const fallback = "Describe the creative…"
  return <div className="lexical-placeholder">{text || fallback}</div>
}

export function InitialContentPlugin({ html }) {
  const [editor] = useLexicalComposerContext()
  const lastApplied = useRef(null)

  useEffect(() => {
    if (lastApplied.current === html) return
    lastApplied.current = html
    editor.update(() => {
      const root = $getRoot()
      // Re-importing replaces the tree; drop stale resolved-language keys so the
      // registry only tracks nodes from this import.
      clearLanguageResolved(editor)
      // Explicitly remove all children to ensure it's empty
      root.getChildren().forEach((child) => child.remove())

      const parser = new DOMParser()
      const doc = parser.parseFromString(html || "", "text/html")
      // No more .trix-content wrapper
      const container = doc.body

      // @lexical/code's importer only reads `data-language`, but the language is
      // encoded differently depending on which renderer produced this HTML:
      // commonmarker (server reopen) uses `<pre lang>`, while renderMarkdown (the
      // markdown→rich toggle) puts it on `<pre><code class="language-X">`. Bridge
      // both onto `data-language` so an explicit fence language survives reopen
      // instead of being dropped (and then defaulted to javascript). Detection
      // still corrects unlabeled blocks.
      bridgeCodeFenceLanguages(container)

      // Color / background-color are bound to text nodes during import by the
      // colorAwareSpanImport html config (see lib/lexical/color_import). We no
      // longer re-apply styles positionally after import, which used to drift
      // onto the wrong text node whenever Lexical split or dropped text nodes.
      syncLexicalStyleAttributes(container)
      // Push color/background-color from non-span elements onto spans so the
      // colorAwareSpanImport config binds it (the span importer can't see it
      // otherwise). Must run after the sync above materializes data-lexical-*.
      normalizeColoredContainers(container)
      const nodes = $generateNodesFromDOM(editor, container)

      markImportedLanguages(editor, nodes)
      appendImportedNodes(root, nodes)

      // A blank line the user typed is an empty paragraph, but the server renders
      // it as a standalone <br> that re-imports as a paragraph holding a
      // LineBreakNode — which Lexical draws as TWO lines, so blank lines grew by
      // one on every reopen. Split those marker paragraphs back into empty
      // paragraphs so reopened blank lines match freshly typed ones. Runs AFTER
      // the trailing-empty cleanup above so an intentional trailing blank line
      // (a marker paragraph the cleanup leaves alone) is preserved, not stripped.
      splitBlankLineParagraphs(root)

      // A trailing top-level image/video/attachment leaves no caret position
      // after it, making the document uneditable. Guarantee an editable
      // paragraph after it. (The RootNode transform below keeps this true while
      // editing; this handles the initial load deterministically regardless of
      // plugin effect ordering.)
      ensureTrailingParagraph(root)
    })
  }, [editor, html])

  return null
}

export function TrailingParagraphPlugin() {
  const [editor] = useLexicalComposerContext()
  useEffect(() => registerTrailingParagraph(editor), [editor])
  return null
}

export function LinkAttributesPlugin() {
  const [editor] = useLexicalComposerContext()

  useEffect(() => {
    return editor.registerUpdateListener(() => {
      const rootElement = editor.getRootElement()
      if (!rootElement) return
      rootElement.querySelectorAll("a").forEach((anchor) => {
        if (!anchor.getAttribute("target")) {
          anchor.setAttribute("target", "_blank")
        }
        const rel = anchor.getAttribute("rel") || ""
        if (!rel.includes("noopener")) {
          anchor.setAttribute("rel", (rel + " noopener").trim())
        }
      })
    })
  }, [editor])

  return null
}

export function CodeHighlightingPlugin() {
  const [editor] = useLexicalComposerContext()

  useEffect(() => {
    const unregisterHighlight = registerCodeHighlighting(editor)

    // registerCodeHighlighting bakes "javascript" onto any code block without a
    // language (its tokenizer default), which then serializes into the canonical
    // markdown as ```javascript — so Ruby/Python/etc. blocks get permanently
    // mislabeled on the first edit. This transform re-detects the real language
    // from the block's content whenever it's unconfirmed (missing or stuck on
    // the javascript default) and corrects the node, so the editor shows — and
    // saves — the right language. An explicit non-default language is left alone.
    const unregisterDetect = editor.registerNodeTransform(CodeNode, (node) => {
      // A language that came from an explicit source label on import is honored
      // verbatim — including "javascript" — so auto-detection never overrides a
      // deliberate choice. Only unlabeled/new blocks (baked to the javascript
      // default) are re-detected from their content.
      if (isLanguageResolved(editor, node.getKey())) return
      const current = node.getLanguage()
      const norm = normalizeFenceLang(current)
      if (norm && norm !== "javascript") return
      const detected = detectCodeLanguage(node.getTextContent(), current)
      if (detected && detected !== "javascript" && detected !== current) {
        node.setLanguage(detected)
      }
    })

    return () => {
      unregisterHighlight()
      unregisterDetect()
    }
  }, [editor])

  return null
}

function appendImportedNodes(root, nodes) {
  // Filter out duplicate image nodes if any
  const uniqueNodes = []
  const seenImages = new Set()

  nodes.forEach(node => {
    // Check if the node is an ImageNode and if it has a getSrc method
    if (node.getType() === 'image' && typeof node.getSrc === 'function') {
      const src = node.getSrc()
      if (!seenImages.has(src)) {
        seenImages.add(src)
        uniqueNodes.push(node)
      }
    } else {
      uniqueNodes.push(node)
    }
  })

  // Text nodes and inline elements (links, etc.) cannot live directly under
  // the root. Minimized HTML stores a single line without its <p> wrapper, so
  // a line like "Hello <strong>World</strong>" re-imports as several
  // top-level inline nodes — group consecutive ones back into one paragraph
  // so the line is not split apart.
  let pendingParagraph = null
  const flushPending = () => {
    if (pendingParagraph) {
      root.append(pendingParagraph)
      pendingParagraph = null
    }
  }
  uniqueNodes.forEach((node) => {
    const isInlineLeaf =
      $isTextNode(node) ||
      $isLineBreakNode(node) ||
      ($isElementNode(node) && node.isInline())
    if (isInlineLeaf) {
      if (!pendingParagraph) pendingParagraph = $createParagraphNode()
      pendingParagraph.append(node)
      return
    }

    flushPending()
    root.append(node)
  })
  flushPending()

  if (root.getChildrenSize() === 0) {
    const paragraph = $createParagraphNode()
    root.append(paragraph)
  }

  normalizeTrailingParagraphs(root)
}

function normalizeTrailingParagraphs(root) {
  let lastChild = root.getLastChild()
  while (
    lastChild &&
    lastChild.getType?.() === "paragraph" &&
    lastChild.getChildrenSize?.() === 0
  ) {
    lastChild.remove()
    lastChild = root.getLastChild()
  }

  if (root.getChildrenSize() === 0) {
    root.append($createParagraphNode())
  }
}

function markImportedLanguages(editor, nodes) {
  // Mark code blocks whose language came from an explicit source label as
  // resolved BEFORE registerCodeHighlighting bakes the "javascript" default
  // onto unlabeled ones. At this point a non-empty language can only be one
  // the bridge set from a real fence/attribute, so the detection transform
  // will honor it verbatim (incl. an explicit "javascript") and only
  // re-detect the still-unlabeled blocks.
  const markExplicitCodeLanguages = (list) => {
    list.forEach((node) => {
      if ($isCodeNode(node)) {
        if (node.getLanguage()) markLanguageResolved(editor, node.getKey())
      } else if ($isElementNode(node) && typeof node.getChildren === "function") {
        markExplicitCodeLanguages(node.getChildren())
      }
    })
  }
  markExplicitCodeLanguages(nodes)
}
