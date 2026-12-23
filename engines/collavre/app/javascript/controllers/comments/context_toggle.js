import { alertDialog } from '../../lib/utils/dialog'

// Saves which contexts are switched off. The chip was toggled before the save,
// so a refused save takes it back. `owner` is the comments--contexts controller.
export async function saveContextToggle(owner, params) {
  const creativeId = owner.creativeId
  const lifetime = owner._contextMutationLifetime
  if (await owner._patchContexts(params) !== false || !owner._isContextMutationCurrent(creativeId, lifetime)) return
  alertDialog(owner._contextUpdateErrorText)
  await owner.loadContexts()
}
