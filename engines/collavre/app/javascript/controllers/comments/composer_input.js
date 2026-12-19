// @ts-check
import { exitResend } from './resend_prefill'

/**
 * @typedef {object} ComposerInput
 * @property {HTMLTextAreaElement} textareaTarget
 * @property {HTMLFormElement} formTarget
 * @property {{connect: () => void}} _drafts
 * @property {() => void} _autoResize
 * @property {() => void} leaveResend
 * @property {(event: KeyboardEvent) => void} composerKeydown
 * @property {(event: KeyboardEvent) => void} handleSend
 * @property {() => boolean} isMentionMenuVisible
 * @property {{cancelAllAgentTasks: () => void} | null} presenceController
 * @property {{content: string} | null} resendSource
 */

/** @param {ComposerInput} form */
export function connectComposerInput(form) {
  // Auto-resize textarea
  form._autoResize = () => {
    const textarea = form.textareaTarget
    textarea.style.height = 'auto'
    const maxHeight = parseInt(getComputedStyle(textarea).lineHeight, 10) * 10 || 200
    textarea.style.height = `${Math.min(textarea.scrollHeight, maxHeight)}px`
  }
  form.textareaTarget.addEventListener('input', form._autoResize)

  // Capture phase: programmatic edits (e.g. speech input) dispatch input
  // events that do not bubble, and resend mode must end before the textarea's
  // own listeners decide whether the text can be saved as a draft.
  form.leaveResend = () => exitResend(form)
  form.formTarget.addEventListener('input', form.leaveResend, true)
  form._drafts.connect()

  form.composerKeydown = (event) => {
    if (event.key === 'Escape') {
      if (form.resendSource) {
        event.preventDefault()
        event.stopPropagation()
        exitResend(form, true)
        return
      }
      form.presenceController?.cancelAllAgentTasks()
      return
    }
    // While an IME is composing (Korean, Japanese, Chinese), Enter confirms
    // the pending syllable rather than submitting. keyCode 229 covers
    // browsers that leave isComposing unset on the keydown itself.
    if (event.isComposing || event.keyCode === 229) return
    if (event.key === 'Enter' && !event.shiftKey) {
      if (form.isMentionMenuVisible()) return
      form.handleSend(event)
    }
  }
  form.textareaTarget.addEventListener('keydown', form.composerKeydown)
}

/** @param {ComposerInput} form */
export function disconnectComposerInput(form) {
  form.formTarget.removeEventListener('input', form.leaveResend, true)
  form.textareaTarget.removeEventListener('input', form._autoResize)
  form.textareaTarget.removeEventListener('keydown', form.composerKeydown)
}
