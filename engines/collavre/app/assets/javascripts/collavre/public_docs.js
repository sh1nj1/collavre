{
  const pages = new Map(Object.entries(JSON.parse(document.body.dataset.pages)))
  const menu = document.querySelector('.menu > details')
  if (menu && matchMedia('(max-width: 860px)').matches) menu.open = false

  // Results name a page and block. Only addresses the server listed for this
  // page are linked, and everything from the response is inserted as text.
  const resultLink = ({ page, section, title, text }) => {
    const path = pages.get(String(page))
    if (!path) return []
    const link = document.createElement('a')
    link.href = path + (section ? `#c-${Number(section)}` : '')
    link.textContent = title
    if (text !== title) {
      const detail = document.createElement('small')
      detail.textContent = text
      link.append(detail)
    }
    return [link]
  }

  const findResults = async (query, signal) => {
    const url = new URL(document.body.dataset.search, location.origin)
    url.searchParams.set('q', query)
    const response = await fetch(url, { signal, headers: { Accept: 'application/json' } })
    if (!response.ok) throw new Error()
    return (await response.json()).results.flatMap(resultLink)
  }

  const moveInResults = (event, input, panel) => {
    // Enter and arrows belong to the input method while it composes Hangul.
    if (event.isComposing) return
    const stops = [input, ...panel.querySelectorAll('a')]
    const at = stops.indexOf(document.activeElement)
    if (event.key === 'Escape') {
      input.focus()
      panel.hidden = true
    } else if (event.key === 'Enter' && at === 0) stops[1]?.click()
    else if (event.key === 'ArrowDown') stops[at + 1]?.focus()
    else if (event.key === 'ArrowUp') stops[at - 1]?.focus()
    else return
    event.preventDefault()
  }

  const addSearch = (target) => {
    const { searching, noResults, searchFailed } = document.body.dataset
    const input = document.createElement('input')
    const panel = document.createElement('div')
    let timer
    let request
    input.type = 'search'
    input.placeholder = target.getAttribute('aria-label')
    input.setAttribute('aria-label', input.placeholder)
    input.disabled = !document.body.dataset.search
    panel.className = 'results'
    panel.hidden = true

    const say = (text) => {
      const line = document.createElement('p')
      line.setAttribute('role', 'status')
      line.textContent = text
      panel.replaceChildren(line)
    }
    const run = async () => {
      const { signal } = request = new AbortController()
      try {
        const links = await findResults(input.value.trim(), signal)
        if (signal.aborted) return
        if (links.length) panel.replaceChildren(...links)
        else say(noResults)
      } catch {
        if (!signal.aborted) say(searchFailed)
      }
    }
    input.addEventListener('input', () => {
      clearTimeout(timer)
      request?.abort()
      panel.hidden = !input.value.trim()
      if (panel.hidden) return
      say(searching)
      timer = setTimeout(run, 250)
    })
    input.addEventListener('focus', () => { panel.hidden = !input.value.trim() })
    target.addEventListener('focusout', (event) => {
      if (event.relatedTarget && !target.contains(event.relatedTarget)) panel.hidden = true
    })
    document.addEventListener('click', (event) => { if (!target.contains(event.target)) panel.hidden = true })
    panel.addEventListener('click', (event) => { if (event.target.closest('a')) panel.hidden = true })
    target.addEventListener('keydown', (event) => moveInResults(event, input, panel))
    target.append(input, panel)
  }
  document.querySelectorAll('[data-action="searchCreatives"]').forEach(addSearch)

  for (const target of document.querySelectorAll('[data-action="toggleTheme"]')) {
    const button = document.createElement('button')
    button.type = 'button'
    button.className = 'theme'
    button.title = target.getAttribute('aria-label')
    button.setAttribute('aria-label', button.title)
    button.addEventListener('click', () => {
      const root = document.documentElement
      const current = root.dataset.theme || (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light')
      root.dataset.theme = current === 'dark' ? 'light' : 'dark'
      try {
        localStorage.setItem('public-docs-theme', root.dataset.theme)
      } catch {
        // Storage is blocked: the choice lasts for this page.
      }
    })
    target.append(button)
  }

  // Switching language keeps the reader at the same section.
  for (const link of document.querySelectorAll('a[hreflang]')) {
    link.addEventListener('click', () => { link.hash = location.hash })
  }

  // Reload once the missing translations are ready, or give up quietly and
  // leave the original text when none arrive.
  const waiting = Number(document.body.dataset.translating)
  const awaitTranslation = async (delay) => {
    await new Promise((resolve) => { setTimeout(resolve, delay) })
    const response = await fetch(location.href).catch(() => null)
    const page = response?.ok && new DOMParser().parseFromString(await response.text(), 'text/html')
    const left = page ? Number(page.body.dataset.translating) : waiting
    const last = delay > 15000
    if (left === 0 || (last && left < waiting)) location.reload()
    else if (last) document.querySelector('.translating')?.remove()
    else awaitTranslation(delay * 1.5)
  }
  if (waiting) awaitTranslation(3000)

  // The clipboard API is missing on plain HTTP, where only a selection can be copied.
  const copy = async (text) => {
    if (navigator.clipboard) return navigator.clipboard.writeText(text)
    const area = document.createElement('textarea')
    area.value = text
    document.body.append(area)
    area.select()
    const copied = document.execCommand('copy')
    area.remove()
    if (!copied) throw new Error()
  }

  for (const target of document.querySelectorAll('[data-action="copyPage"]')) {
    const button = document.createElement('button')
    const label = target.getAttribute('aria-label')
    button.type = 'button'
    button.textContent = label
    button.addEventListener('click', async () => {
      const blocks = document.querySelectorAll('main > h1, main > section')
      try {
        await copy([...blocks].map((block) => block.innerText.trim()).filter(Boolean).join('\n\n'))
        button.textContent = document.body.dataset.copied
        setTimeout(() => { button.textContent = label }, 2000)
      } catch {
        button.textContent = label
      }
    })
    target.append(button)
  }

  // Mark the outline entry whose section was scrolled past most recently.
  const outline = document.querySelector('.toc')
  const entries = [...document.querySelectorAll('.toc a')].flatMap((link) => {
    const section = document.getElementById(link.hash.slice(1))
    return section ? [{ link, section }] : []
  })
  if (entries.length) {
    const track = () => {
      const atEnd = scrollY > 0 && innerHeight + scrollY >= document.documentElement.scrollHeight - 2
      const passed = entries.filter(({ section }) => section.getBoundingClientRect().top <= 120)
      const { link } = atEnd ? entries.at(-1) : passed.at(-1) ?? entries[0]
      if (link.hasAttribute('aria-current')) return
      for (const entry of entries) entry.link.removeAttribute('aria-current')
      link.setAttribute('aria-current', 'location')
      outline.scrollTop = link.offsetTop - outline.clientHeight / 2
    }
    addEventListener('scroll', track, { passive: true })
    addEventListener('resize', track)
    track()
  }

  // Only request another canonical public page from this origin. Copy text
  // and fragment identifiers, never markup or event handlers from the response.
  for (const node of document.querySelectorAll('details[data-action="loadCreativeTree"]')) {
    node.addEventListener('toggle', async () => {
      if (!node.open || node.dataset.loading || node.querySelector('nav')) return
      const path = pages.get(node.dataset.id)
      if (!path) return
      const url = new URL(path, location.origin)
      node.dataset.loading = 'true'
      node.querySelector('small')?.remove()
      try {
        const response = await fetch(url, { credentials: 'preview' in document.body.dataset ? 'same-origin' : 'omit', redirect: 'error' })
        if (!response.ok) throw new Error()
        const page = new DOMParser().parseFromString(await response.text(), 'text/html')
        const tree = document.createElement('nav')
        for (const section of page.querySelectorAll('.toc a')) {
          const hash = section.getAttribute('href')
          if (!/^#c-\d+$/.test(hash)) continue
          const anchor = document.createElement('a')
          anchor.href = url.href + hash
          anchor.textContent = section.textContent
          tree.append(anchor)
        }
        if (tree.childElementCount) node.append(tree)
        else node.hidden = true
      } catch {
        const error = document.createElement('small')
        error.textContent = document.body.dataset.retry
        node.append(error)
      } finally {
        delete node.dataset.loading
      }
    })
  }
}

// A template preview navigates between its own pages only.
if ('preview' in document.body.dataset) {
  const paths = Object.values(JSON.parse(document.body.dataset.pages))
  const own = new Set(paths.map((path) => new URL(path, location.origin).pathname))
  for (const link of document.querySelectorAll('a[href]')) {
    if (link.origin === location.origin && own.has(link.pathname)) continue
    link.target = '_blank'
    link.rel = 'noopener'
  }
}
