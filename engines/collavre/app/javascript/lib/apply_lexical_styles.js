// @ts-check
import {syncLexicalStyleAttributes} from "./lexical/style_attributes"

/** @param {ParentNode} [root] */
export function applyLexicalStyles(root = document) {
  syncLexicalStyleAttributes(root)
}

/** @param {Event} event */
const handleLoad = (event) => {
  const target = event?.target instanceof Element ? event.target : document
  applyLexicalStyles(target)
}

document.addEventListener("turbo:load", handleLoad)
document.addEventListener("turbo:frame-load", handleLoad)

applyLexicalStyles(document)
