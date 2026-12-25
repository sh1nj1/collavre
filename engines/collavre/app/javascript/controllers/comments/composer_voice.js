import { alertDialog } from '../../lib/utils/dialog'
import { openingFocusOptions } from './popup_focus'

export function handleVoiceToggle(owner, event) {
  event.preventDefault()
  if (owner.listening) {
    owner.stopSpeechRecognition()
  } else {
    owner.startSpeechRecognition()
  }
}

export function setupSpeechRecognition(owner) {
  if (owner.recognition) return true

  const SpeechRecognition = window.SpeechRecognition || window.webkitSpeechRecognition
  if (!SpeechRecognition) {
    alertDialog(owner.element.dataset.speechUnavailableText || 'Speech recognition not supported')
    return false
  }

  owner.recognition = new SpeechRecognition()
  owner.recognition.continuous = true
  owner.recognition.interimResults = false
  owner.recognition.lang = document.documentElement.lang || 'ko-KR'
  owner.recognition.addEventListener('start', owner.handleRecognitionStart)
  owner.recognition.addEventListener('end', owner.handleRecognitionEnd)
  owner.recognition.addEventListener('result', owner.handleRecognitionResult)
  owner.recognition.addEventListener('error', owner.handleRecognitionError)
  return true
}

export function startSpeechRecognition(owner) {
  if (!owner.setupSpeechRecognition() || owner.listening) return
  owner.voiceFocusOptions = openingFocusOptions(owner.voiceButtonTarget)
  owner.listening = true
  owner.tryStartRecognition()
}

export function stopSpeechRecognition(owner) {
  owner.listening = false
  if (owner.recognition) {
    if (owner.recognitionActive) {
      owner.recognition.stop()
    } else {
      if (owner.recognition.abort) owner.recognition.abort()
      try {
        owner.recognition.stop()
      } catch {
        // ignore invalid state errors from stopping before start
      }
    }
  }
  owner.updateVoiceButton(false)
}

export function tryStartRecognition(owner) {
  if (!owner.recognition || owner.recognitionActive) return
  try {
    owner.recognition.start()
  } catch (error) {
    owner.handleRecognitionError(error)
  }
}

export function handleRecognitionStart(owner) {
  owner.nextFinalIndex = 0
  owner.lastVoiceResult = null
  owner.recognitionActive = true
  if (!owner.listening) {
    owner.recognition.stop()
    return
  }
  owner.updateVoiceButton(true)
}

export function handleRecognitionEnd(owner) {
  owner.recognitionActive = false
  if (owner.listening) {
    owner.tryStartRecognition()
  } else {
    owner.updateVoiceButton(false)
  }
}

export function handleRecognitionResult(owner, event) {
  const start = Math.max(event.resultIndex, owner.nextFinalIndex ?? 0)
  let value = owner.textareaTarget.value
  for (let i = start; i < event.results.length; i++) {
    const result = event.results[i]
    if (!result.isFinal) break
    owner.nextFinalIndex = i + 1
    const transcript = result[0]?.transcript.trim()
    if (!transcript) continue

    const previous = owner.lastVoiceResult
    const base = extendsAndroidResult(previous, value, transcript, { time: event.timeStamp, firstInEvent: i === start })
      ? previous.base : value
    const separator = base && !base.endsWith(' ') ? ' ' : ''
    value = base + separator + transcript
    owner.lastVoiceResult = { base, value, transcript, confidence: result[0].confidence, time: event.timeStamp }
  }

  if (value === owner.textareaTarget.value) return
  owner.textareaTarget.value = value
  owner.textareaTarget.dispatchEvent(new Event('input'))
  owner.focusTextarea(owner.voiceFocusOptions)
}

// Some Android engines label partial hypotheses as finals. Only replace the
// unedited last segment when it was provisional or the update came in a burst.
function extendsAndroidResult(previous, value, transcript, { time, firstInEvent }) {
  return previous && previous.value === value && /Android/i.test(navigator.userAgent) &&
    transcript.startsWith(previous.transcript) &&
    (previous.confidence === 0 ||
      (time - previous.time <= 250 && (firstInEvent || transcript === previous.transcript)))
}

export function handleRecognitionError(owner) {
  owner.listening = false
  owner.recognitionActive = false
  owner.updateVoiceButton(false)
}

export function updateVoiceButton(owner, active) {
  if (!owner.voiceButtonTarget) return
  const button = owner.voiceButtonTarget
  const label = active
    ? owner.element.dataset.voiceStopText || '중지'
    : owner.element.dataset.voiceStartText || '음성'
  button.title = label
  button.setAttribute('aria-label', label)
  const caption = button.querySelector('.composer-action-label') || button
  caption.textContent = label
  button.classList.toggle('voice-input-active', active)
}

export function teardownSpeechRecognition(owner) {
  if (!owner.recognition) return
  owner.stopSpeechRecognition()
  owner.recognition.removeEventListener('start', owner.handleRecognitionStart)
  owner.recognition.removeEventListener('end', owner.handleRecognitionEnd)
  owner.recognition.removeEventListener('result', owner.handleRecognitionResult)
  owner.recognition.removeEventListener('error', owner.handleRecognitionError)
  owner.recognition = null
}
