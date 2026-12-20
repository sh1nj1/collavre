export function normalizeBoolean(value) {
  return value === true || value === 'true' || value === ''
}

export function setDatasetValue(element, key, value) {
  if (!element) return
  if (value === undefined || value === null) {
    delete element.dataset[key]
  } else {
    element.dataset[key] = String(value)
  }
}
