{
  const pages = new Map(Object.entries(JSON.parse(document.body.dataset.pages)))
  const menu = document.querySelector('.menu > details')
  if (menu && matchMedia('(max-width: 860px)').matches) menu.open = false

  for (const target of document.querySelectorAll('[data-action="searchCreatives"]')) {
    const input = document.createElement('input')
    input.type = 'search'
    input.placeholder = target.getAttribute('aria-label')
    input.setAttribute('aria-label', input.placeholder)
    input.addEventListener('input', () => {
      const query = input.value.trim().toLowerCase()
      if (menu && query) menu.open = true
      for (const entry of document.querySelectorAll('.entry')) {
        entry.hidden = !entry.querySelector('a')?.textContent.toLowerCase().includes(query)
      }
    })
    target.append(input)
  }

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
