import { buildTypingEntry } from '../typing_entry'

const labels = { typingText: 'Typing', workingText: 'Working', waitingText: 'Waiting' }

describe('buildTypingEntry', () => {
  test('a human without participant data shows a typing ripple around an initial', () => {
    const entry = buildTypingEntry({ name: 'Ada', isAgent: false, labels })

    expect(entry.className).toBe('typing-entry')
    expect(entry.dataset.state).toBe('typing')
    expect(entry.getAttribute('aria-label')).toBe('Ada — Typing')
    expect(entry.querySelector('.avatar-initial').textContent).toBe('A')
    expect(entry.lastChild.textContent).toBe('Ada')
  })

  test('a human with an uploaded avatar shows the image without an initial', () => {
    const entry = buildTypingEntry({ name: 'Ada', user: { avatar_url: '/a.png' }, isAgent: false, labels })

    expect(entry.dataset.state).toBe('typing')
    expect(entry.lastChild.textContent).toBe('Ada')
    expect(entry.querySelector('img').getAttribute('src')).toBe('/a.png')
    expect(entry.querySelector('.avatar-initial')).toBeNull()
    expect(entry.querySelector('.avatar-wrapper').getAttribute('aria-hidden')).toBe('true')
  })

  test('a default avatar is overlaid with the participant initial', () => {
    const user = { avatar_url: '/default.png', default_avatar: true, initial: 'A' }
    const entry = buildTypingEntry({ name: 'Ada', user, isAgent: false, labels })

    expect(entry.querySelector('img')).not.toBeNull()
    expect(entry.querySelector('.avatar-initial').textContent).toBe('A')
  })

  test('a streaming agent is marked working and falls back to the first letter of its name', () => {
    const entry = buildTypingEntry({ name: '봇', isAgent: true, agentState: 'streaming', labels })

    expect(entry.dataset.state).toBe('working')
    expect(entry.title).toBe('Working')
    expect(entry.getAttribute('role')).toBe('img')
    expect(entry.getAttribute('aria-label')).toBe('봇 — Working')
    expect(entry.querySelector('img')).toBeNull()
    expect(entry.querySelector('.avatar-initial').textContent).toBe('봇')
    expect(entry.lastChild.textContent).toBe('봇')
  })

  test('a non-streaming agent is marked waiting', () => {
    const entry = buildTypingEntry({ name: 'Bot', isAgent: true, agentState: 'thinking', labels })

    expect(entry.dataset.state).toBe('waiting')
    expect(entry.getAttribute('aria-label')).toBe('Bot — Waiting')
  })

  test('an agent with no name yet renders an empty initial', () => {
    const entry = buildTypingEntry({ name: undefined, isAgent: true, agentState: 'thinking', labels })

    expect(entry.querySelector('.avatar-initial').textContent).toBe('')
  })

  test('an agent with an empty name renders an empty initial', () => {
    const entry = buildTypingEntry({ name: '', isAgent: true, labels })

    expect(entry.querySelector('.avatar-initial').textContent).toBe('')
  })
})
