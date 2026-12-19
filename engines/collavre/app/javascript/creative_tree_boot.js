// A small async entry point in the document head. The main bundle removes
// the marker when it connects first, so a slow script cannot double-fetch.
import { startTreeRequest } from './creatives/tree_initial_request'

const script = document.head.querySelector('script[data-initial-tree-url]')
if (script) script.treeRequest = startTreeRequest(script.dataset.initialTreeUrl)
