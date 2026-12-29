import SearchCombobox, { escapeOption } from '../lib/search_combobox'
import { WorkflowRulePanel } from './workflow_rule/rule_panel'

export class CreativeTypeEditor {
  constructor(form, onChange, isSaving = () => false) {
    this.root = form.querySelector('[data-creative-type-editor]')
    // Rule settings follow the saved type, so they live alongside the selector.
    this.rulePanel = new WorkflowRulePanel(form)
    if (!this.root) return
    this.input = this.root.querySelector('[role="combobox"]')
    this.field = this.root.querySelector('[name="creative[creative_type]"]')
    this.error = this.root.querySelector('[role=alert]')
    this.protectedLabels = JSON.parse(this.root.dataset.protectedLabels || '{}')
    // Server-rendered registry protection ("both" / "one_way") by type key.
    // Neither kind can be typed in as a custom type or left once set here.
    this.typeProtection = JSON.parse(this.root.dataset.typeProtection || '{}')
    this.trigger = this.root.querySelector('.creative-type-trigger')
    this.label = this.trigger.querySelector('[data-type-value]')
    this.cancelButton = this.root.querySelector('[data-type-cancel]')
    this.presets = form.querySelector('[data-template-presets]')
    // Like the type, a preset is only submitted once picked, so an unrelated
    // save cannot restore one that was changed elsewhere in the meantime.
    this.presetField = this.presets?.querySelector('[type=hidden]')
    this.presets?.addEventListener('click', event => {
      if (!event.target.matches('input[type=radio]')) return
      this.submitPreset(event.target.value)
      this.field.disabled = false
      onChange(event.target.dataset.source)
    })
    this.options = JSON.parse(this.root.dataset.options)
    this.popup = new SearchCombobox(this.root.querySelector('.common-popup'), {
      input: this.input, allowCustom: true, addLabel: this.root.dataset.addLabel,
      anchor: this.trigger,
      closeOnOutsideClick: false,
      onClose: () => this.trigger.setAttribute('aria-expanded', 'false'),
      renderItem: item => (item.value === this.field.value ? '✓ ' : '') + escapeOption(item.name),
      onSelect: item => {
        this.select(item)
        onChange()
      }
    })
    this.cancelButton.addEventListener('click', () => {
      this.revert(isSaving())
      onChange()
    })
    // Keep focus in the search field until the trigger click toggles it closed.
    this.trigger.addEventListener('mousedown', event => event.preventDefault())
    this.trigger.addEventListener('click', () => {
      if (this.popup.isOpen()) return this.closeSearch()
      this.input.value = ''
      this.trigger.setAttribute('aria-expanded', 'true')
      this.show('')
      // CommonPopup reveals itself in the next frame.
      requestAnimationFrame(() => {
        if (this.popup.isOpen()) this.input.focus({ preventScroll: true })
      })
    })
    this.input.addEventListener('input', () => this.show(this.input.value))
    this.input.addEventListener('keydown', event => this.keydown(event))
    this.input.addEventListener('blur', () => this.popup.hide())
  }

  submitPreset(value) {
    this.presetField.value = value
    this.presetField.disabled = false
  }

  select(item) {
    if (item.custom) this.options.push({ value: item.value, name: item.value })
    this.error.textContent = ''
    this.field.value = item.value
    this.field.disabled = false
    this.restoreLabel()
    this.closeSearch()
    if (item.value === 'workflow_rule') this.rulePanel.previewTemplates()
    else this.rulePanel.hide()
  }

  // A save in flight may still carry the abandoned type, so the baseline stays
  // enabled to be sent after it.
  revert(saving) {
    this.rulePanel.hide()
    this.field.value = this.baseline
    this.field.disabled = !saving
    this.restoreLabel()
    this.closeSearch()
    this.error.textContent = ''
  }

  closeSearch() {
    this.popup.hide()
    this.trigger.focus({ preventScroll: true })
  }

  show(query) {
    this.popup.showOptions(this.options, query, {
      canAdd: value => value.length <= 64 && !this.isProtected(value)
    })
  }

  isProtected(value) {
    return Object.prototype.hasOwnProperty.call(this.typeProtection, value)
  }

  keydown(event) {
    if (event.isComposing || event.keyCode === 229 || event.key === 'Tab') return
    if (event.key === 'Escape') this.closeSearch()
    else if (!this.popup.handleKey(event) && event.key !== 'Enter') return
    event.preventDefault()
    event.stopPropagation()
  }

  restoreLabel() {
    this.label.textContent = this.options.find(item => item.value === this.field.value)?.name || this.protectedLabels[this.field.value] || this.field.value
    this.trigger.title = this.label.textContent
    this.cancelButton.hidden = this.field.value === this.baseline
    if (this.presets) this.presets.hidden = this.presets.disabled = this.field.value !== 'template'
  }

  load(data = {}) {
    if (!this.root) return
    this.popup.hide()
    this.error.textContent = ''
    this.baseline = data.creative_type || ''
    for (const input of this.presets?.querySelectorAll('[type=radio]') || []) {
      input.checked = this.baseline === 'template' && input.value === (data.template_preset ?? data.data?.template_preset)
    }
    if (this.presetField) this.presetField.disabled = true
    this.field.value = this.baseline
    this.field.disabled = true
    this.syncSelection()
    this.rulePanel.sync(data.id, this.baseline)
  }

  syncSelection() {
    this.input.disabled = this.isProtected(this.field.value)
    this.trigger.disabled = this.input.disabled
    if (this.field.value && !this.input.disabled && !this.options.some(item => item.value === this.field.value)) {
      this.options.push({ value: this.field.value, name: this.field.value })
    }
    this.restoreLabel()
  }

  acknowledgeSave(snapshot, data, currentTree, savedTree) {
    if (!currentTree || currentTree === savedTree) this.saved(data, snapshot.creativeType, snapshot.templatePreset)
    return snapshot
  }

  get templatePreset() {
    return this.presetField?.matches(':enabled') ? this.presetField.value : undefined
  }

  // Whether a type or preset picked during the save still has to be sent.
  keepsNewerPick(value, savedPreset, preset) {
    if (this.templatePreset !== undefined && this.templatePreset !== savedPreset) return true
    if (this.value === undefined || this.field.value === value) return false
    // The saved type dropped the preset; a template restored mid-save sends it again.
    if (this.baseline !== 'template' && this.field.value === 'template' && preset) this.submitPreset(preset.value)
    return true
  }

  saved(data, value, savedPreset) {
    if (!this.root) return
    this.baseline = data.creative_type ?? this.baseline
    const preset = this.presets?.querySelector('input:checked')
    if (this.keepsNewerPick(value, savedPreset, preset)) return this.restoreLabel()
    if (this.baseline !== 'template' && preset) preset.checked = false
    if (this.presetField) this.presetField.disabled = true
    this.error.textContent = ''
    this.field.value = data.creative_type ?? value ?? this.field.value
    this.field.disabled = true
    this.syncSelection()
    this.rulePanel.sync(data.id, this.field.value)
  }

  async failed(response) {
    if (this.root) {
      this.rulePanel.cancelPreview()
      const data = await response.clone().json().catch(() => ({}))
      this.error.textContent = data.error || data.errors?.join(' ') || this.root.dataset.saveFailed
    }
    return response
  }

  dispose() {
    this.popup?.hide()
    this.rulePanel?.dispose()
  }

  needsFlush(pending, saving) {
    return pending || saving || this.value !== undefined
  }

  async flush(save) {
    let response = await save()
    while (this.value !== undefined && response?.ok !== false) response = await save()
    return response
  }

  async beforeMove(close) {
    return this.value === undefined || await close() !== 'save-failed'
  }

  get selectedLabel() {
    return this.label.textContent
  }

  get selectedValue() {
    return this.field?.value
  }

  get value() {
    return this.field && !this.field.disabled ? this.field.value : undefined
  }
}
