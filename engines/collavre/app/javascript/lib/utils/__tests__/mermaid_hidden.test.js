/** @jest-environment jsdom */
import { jest } from '@jest/globals'

const mermaid = {
  initialize: jest.fn(),
  run: jest.fn(async ({ nodes }) => nodes.forEach(node => node.setAttribute('data-processed', 'true'))),
}
jest.unstable_mockModule('mermaid', () => ({ default: mermaid }))

// Mermaid measures the text it lays out, so a chart drawn where nothing is
// displayed (a folded sub-topic source pane) fails as a "syntax error".
describe('renderMermaidDiagrams for charts that are not displayed', () => {
  let observers
  let renderMermaidDiagrams

  class FakeResizeObserver {
    constructor(callback) {
      this.callback = callback
      this.targets = new Set()
      observers.push(this)
    }

    observe(target) { this.targets.add(target) }
    unobserve(target) { this.targets.delete(target) }
  }

  const chart = (displayed) => {
    const element = document.createElement('div')
    element.className = 'mermaid-chart'
    element.textContent = 'graph TD\n A --> B'
    element.displayed = displayed
    element.getClientRects = () => (element.displayed ? [{}] : [])
    document.body.appendChild(element)
    return element
  }
  const notify = async (...targets) => {
    observers[0].callback(targets.map(target => ({ target })))
    await new Promise(resolve => setTimeout(resolve, 0))
  }

  beforeEach(async () => {
    jest.resetModules()
    jest.clearAllMocks()
    observers = []
    global.ResizeObserver = FakeResizeObserver
    ;({ renderMermaidDiagrams } = await import('../markdown'))
  })

  afterEach(() => {
    delete global.ResizeObserver
    document.body.innerHTML = ''
  })

  test('draws displayed charts at once and the others when they are first shown', async () => {
    const shown = chart(true)
    const folded = chart(false)

    await renderMermaidDiagrams(document.body)

    expect(mermaid.run.mock.calls).toEqual([[{ nodes: [shown] }]])
    expect([...observers[0].targets]).toEqual([folded])

    await notify(folded)
    expect(mermaid.run).toHaveBeenCalledTimes(1)

    folded.displayed = true
    await notify(folded)
    expect(mermaid.run).toHaveBeenLastCalledWith({ nodes: [folded] })
    expect(observers[0].targets.size).toBe(0)
  })

  test('waits once for a chart however often it is asked for', async () => {
    const folded = chart(false)

    await renderMermaidDiagrams(document.body)
    await renderMermaidDiagrams(document.body)

    expect(mermaid.run).not.toHaveBeenCalled()
    expect(observers.length).toBe(1)
    expect([...observers[0].targets]).toEqual([folded])
  })

  test('stops waiting for removed charts, even when the next message has none', async () => {
    const removed = chart(false)
    const kept = chart(false)
    await renderMermaidDiagrams(document.body)

    removed.remove()
    await renderMermaidDiagrams(document.createElement('div'))

    expect([...observers[0].targets]).toEqual([kept])

    kept.displayed = true
    await notify(kept)
    expect(mermaid.run.mock.calls).toEqual([[{ nodes: [kept] }]])
  })

  test('draws a removed chart that is put back and asked for again', async () => {
    const folded = chart(false)
    await renderMermaidDiagrams(document.body)
    folded.remove()
    await renderMermaidDiagrams(document.body)
    expect(observers[0].targets.size).toBe(0)

    document.body.appendChild(folded)
    await renderMermaidDiagrams(document.body)
    folded.displayed = true
    await notify(folded)

    expect(mermaid.run.mock.calls).toEqual([[{ nodes: [folded] }]])
  })

  test('draws every chart where sizes cannot be observed', async () => {
    delete global.ResizeObserver
    const folded = chart(false)

    await renderMermaidDiagrams(document.body)

    expect(mermaid.run).toHaveBeenCalledWith({ nodes: [folded] })
  })

  test('a chart that cannot be drawn is reported, not thrown', async () => {
    const warn = jest.spyOn(console, 'warn').mockImplementation(() => {})
    mermaid.run.mockRejectedValueOnce(new Error('bad chart'))
    chart(true)

    await renderMermaidDiagrams(document.body)

    expect(warn).toHaveBeenCalledWith('Mermaid rendering failed:', expect.any(Error))
    warn.mockRestore()
  })
})
