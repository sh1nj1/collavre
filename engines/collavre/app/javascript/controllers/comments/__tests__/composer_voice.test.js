/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import FormController from '../form_controller'

class Recognition extends EventTarget {
  start = jest.fn()
  stop = jest.fn()
  abort = jest.fn()
}

let host
beforeEach(() => {
  window.SpeechRecognition = Recognition
  host = {
    __proto__: FormController.prototype,
    element: document.createElement('div'),
    voiceButtonTarget: document.createElement('button'),
    textareaTarget: document.createElement('textarea'),
    focusTextarea: jest.fn(),
  }
  host.handleRecognitionStart = host.handleRecognitionStart.bind(host)
  host.handleRecognitionEnd = host.handleRecognitionEnd.bind(host)
  host.handleRecognitionError = host.handleRecognitionError.bind(host)
  host.handleRecognitionResult = host.handleRecognitionResult.bind(host)
  host.voiceButtonTarget.innerHTML = '<svg></svg><span class="composer-action-label"></span>'
  Object.assign(host.element.dataset, { voiceStopText: 'Stop', voiceStartText: 'Start' })
})
afterEach(() => {
  delete window.SpeechRecognition
  delete window.webkitSpeechRecognition
})

test('dictation appends text, restarts on end, and removes listeners on teardown', () => {
  const event = new Event('click', { cancelable: true })
  host.handleVoiceToggle(event)
  expect(event.defaultPrevented).toBe(true)
  const recognition = host.recognition
  expect(host.setupSpeechRecognition()).toBe(true)
  expect(recognition.start).toHaveBeenCalledTimes(1)
  recognition.dispatchEvent(new Event('start'))
  expect(host.voiceButtonTarget.textContent).toBe('Stop')
  expect(host.voiceButtonTarget.title).toBe('Stop')
  expect(host.voiceButtonTarget.getAttribute('aria-label')).toBe('Stop')
  expect(host.voiceButtonTarget.querySelector('svg')).not.toBeNull()
  host.textareaTarget.value = 'hello'
  const input = jest.fn()
  host.textareaTarget.addEventListener('input', input)
  recognition.dispatchEvent(Object.assign(new Event('result'), {
    results: [[], Object.assign([{ transcript: 'world' }], { isFinal: true })], resultIndex: 1,
  }))
  expect(host.textareaTarget.value).toBe('hello world')
  expect(input).toHaveBeenCalledTimes(1)
  recognition.dispatchEvent(new Event('end'))
  expect(recognition.start).toHaveBeenCalledTimes(2)
  recognition.dispatchEvent(new Event('start'))
  host.handleVoiceToggle(event)
  expect(recognition.stop).toHaveBeenCalledTimes(1)
  recognition.dispatchEvent(new Event('end'))
  expect(host.voiceButtonTarget.textContent).toBe('Start')
  host.teardownSpeechRecognition()
  expect(host.recognition).toBeNull()
  recognition.dispatchEvent(new Event('start'))
  expect(host.recognitionActive).toBe(false)
})

test('stopping before start tolerates an invalid browser state and stops a late start', () => {
  window.webkitSpeechRecognition = Recognition
  delete window.SpeechRecognition
  host.startSpeechRecognition()
  const { recognition } = host
  recognition.stop.mockImplementationOnce(() => { throw new Error('not started') })
  host.stopSpeechRecognition()
  expect(recognition.abort).toHaveBeenCalledTimes(1)
  recognition.dispatchEvent(new Event('start'))
  expect(recognition.stop).toHaveBeenCalledTimes(2)
})

test('a failed start returns to idle and permits a retry', () => {
  host.setupSpeechRecognition()
  host.recognition.start.mockImplementationOnce(() => { throw new Error('busy') })
  host.startSpeechRecognition()
  expect(host.listening).toBe(false)
  expect(host.recognitionActive).toBe(false)
  expect(host.voiceButtonTarget.textContent).toBe('Start')
  host.startSpeechRecognition()
  expect(host.recognition.start).toHaveBeenCalledTimes(2)
})

test('an unavailable speech API displays the localized warning without starting', () => {
  delete window.SpeechRecognition
  host.element.dataset.speechUnavailableText = 'No voice input'
  host.startSpeechRecognition()
  expect(document.querySelector('dialog').textContent).toContain('No voice input')
  expect(host.listening).toBeFalsy()
  document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }))
})

function finalResult(transcript, confidence = 0.9) {
  return Object.assign([{ transcript, confidence }], { isFinal: true })
}

test('consumes each changed final once and only uses its best alternative', () => {
  const first = finalResult('아주')
  first.push({ transcript: 'alternative' })
  const results = [finalResult('old'), first, finalResult('아주 좋아'), [{ transcript: 'interim' }]]
  host.handleRecognitionResult({ results, resultIndex: 1 })
  host.handleRecognitionResult({ results, resultIndex: 1 })
  expect(host.textareaTarget.value).toBe('아주 아주 좋아')
  results[3] = finalResult('  ')
  host.handleRecognitionResult({ results, resultIndex: 3 })
  expect(host.focusTextarea).toHaveBeenCalledTimes(1)
})

describe('Android continuous recognition', () => {
  beforeEach(() => {
    jest.spyOn(navigator, 'userAgent', 'get').mockReturnValue('Android')
  })
  afterEach(() => jest.restoreAllMocks())

  test('replaces cumulative partials reported as finals and ignores a rapid duplicate', () => {
    host.textareaTarget.value = '초안 '
    const results = [finalResult('오늘', 0)]
    host.handleRecognitionResult({ results, resultIndex: 0, timeStamp: 100 })
    results.push(finalResult('오늘 회의', 0), finalResult('오늘 회의는'))
    host.handleRecognitionResult({ results, resultIndex: 1, timeStamp: 900 })
    results.push(finalResult('오늘 회의는'))
    host.handleRecognitionResult({ results, resultIndex: 3, timeStamp: 1000 })
    expect(host.textareaTarget.value).toBe('초안 오늘 회의는')
    expect(host.focusTextarea).toHaveBeenCalledTimes(2)
  })

  test('keeps deliberate repetition across confident segments in one event', () => {
    const results = [finalResult('아주'), finalResult('아주 좋아')]
    host.handleRecognitionResult({ results, resultIndex: 0, timeStamp: 100 })
    expect(host.textareaTarget.value).toBe('아주 아주 좋아')
  })

  test('preserves distinct segments, later repetitions, edits and new sessions', () => {
    const results = []
    function speak(text, timeStamp) {
      results.push(finalResult(text))
      host.handleRecognitionResult({ results, resultIndex: results.length - 1, timeStamp })
    }
    speak('아주', 100)
    speak('아주 좋아', 800)
    speak('네', 900)
    speak('네', 1700)
    expect(host.textareaTarget.value).toBe('아주 아주 좋아 네 네')
    host.textareaTarget.value = '수정 네'
    speak('네 맞아요', 1800)
    expect(host.textareaTarget.value).toBe('수정 네 네 맞아요')
    host.startSpeechRecognition()
    host.recognition.dispatchEvent(new Event('start'))
    results.length = 0
    speak('네 맞아요', 1900)
    expect(host.textareaTarget.value).toBe('수정 네 네 맞아요 네 맞아요')
  })
})
