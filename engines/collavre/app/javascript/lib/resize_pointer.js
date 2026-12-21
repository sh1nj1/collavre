// Track a single pointer even if another finger touches the divider.
export class ResizePointer {
  constructor(handle) {
    this.handle = handle
    this.id = null
  }

  start(event) {
    if (event.button !== 0 || this.id !== null) return false
    event.preventDefault()
    this.handle.setPointerCapture?.(event.pointerId)
    this.id = event.pointerId
    return true
  }

  release() {
    if (this.id === null) return
    if (this.handle.hasPointerCapture?.(this.id) !== false) {
      this.handle.releasePointerCapture?.(this.id)
    }
    this.id = null
  }
}
