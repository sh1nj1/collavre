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

  get(placement) {
    return this.#placements.get(placement)
  }
}

export const creativeStore = new CreativeStore()
