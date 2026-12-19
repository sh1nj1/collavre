/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import ParticipantRefresh from '../participant_refresh'

test('polling pauses while hidden and resumes once on return until stopped', () => {
  jest.useFakeTimers()
  const refresh = new ParticipantRefresh()
  const reload = jest.fn()
  const hidden = jest.spyOn(document, 'hidden', 'get').mockReturnValue(true)
  const change = value => {
    hidden.mockReturnValue(value)
    document.dispatchEvent(new Event('visibilitychange'))
  }
  refresh.start(reload)
  jest.advanceTimersByTime(60000)
  expect(reload).not.toHaveBeenCalled()
  change(false)
  expect(reload).toHaveBeenCalledTimes(1)
  jest.advanceTimersByTime(60000)
  change(true)
  jest.advanceTimersByTime(60000)
  expect(reload).toHaveBeenCalledTimes(2)
  refresh.stop()
  change(false)
  expect(reload).toHaveBeenCalledTimes(2)
  hidden.mockRestore()
  jest.useRealTimers()
})
