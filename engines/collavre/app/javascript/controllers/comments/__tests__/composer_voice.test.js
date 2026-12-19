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
  host.textareaTarget.value = 'hello'
  const input = jest.fn()
  host.textareaTarget.addEventListener('input', input)
  recognition.dispatchEvent(Object.assign(new Event('result'), {
    results: [[], [{ transcript: 'world' }]], resultIndex: 1,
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
