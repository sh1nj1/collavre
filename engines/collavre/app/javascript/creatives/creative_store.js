// Each placement owns its server data. Linked rows may share an origin but
// never share permissions, templates or child lists. Detached rows expire
// without a sweep, including rows removed by Turbo or drag and drop.
export class CreativeStore {
  #placements = new WeakMap()

  patch(placement, data) {
    const previous = this.#placements.get(placement)
    const { children_container: branch, ...fields } = data
    const entry = previous?.id === data.id ? { ...previous, ...fields } : fields
    // Child payloads live on their own placements, not in every ancestor.
    if (branch !== undefined) entry.branch = branch && {
      url: branch.load_url, id: branch.id, level: branch.level,
    }
    this.#placements.set(placement, entry)
    return entry
  }

  // Scope an ordered index to one operation. Restoring hundreds of rows used
  // to query and copy every row once per ID. Lazy expansions can add or remove
  // placements between awaits, so invalidate on structural changes only.
  async withIndex(root, operation) {
    let rows
    const observer = new MutationObserver(records => {
      if (records.some(changesPlacements)) rows = null
    })
    observer.observe(root, { subtree: true, childList: true, attributeFilter: ['creative-id'] })
    const find = id => {
      if (!rows || observer.takeRecords().some(changesPlacements)) rows = indexRows(root)
      return rows.get(String(id))?.[0] || null
    }
    try {
      return await operation(find)
    } finally {
      observer.disconnect()
    }
  }

  get(placement) {
    return this.#placements.get(placement)
  }
}

export const creativeStore = new CreativeStore()

const selector = 'creative-tree-row[creative-id]'

function changesPlacements(record) {
  if (record.type === 'attributes') return true
  return [...record.addedNodes, ...record.removedNodes].some(node =>
    node.matches?.(selector) || node.querySelector?.(selector))
}

function indexRows(root) {
  const rows = new Map()
  for (const row of root.querySelectorAll(selector)) {
    const id = row.getAttribute('creative-id')
    if (!rows.has(id)) rows.set(id, [])
    rows.get(id).push(row)
  }
  return rows
}
