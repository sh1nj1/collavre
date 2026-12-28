(() => {
  const pages = new Map(Object.entries(JSON.parse(document.body.dataset.pages)))
  const menu = document.querySelector('.menu > details')
  if (menu && matchMedia('(max-width: 780px)').matches) menu.open = false

  for (const target of document.querySelectorAll('[data-action="searchCreatives"]')) {
    const input = document.createElement('input')
    input.type = 'search'
    input.placeholder = target.getAttribute('aria-label')
    input.setAttribute('aria-label', input.placeholder)
    input.addEventListener('input', () => {
      const query = input.value.trim().toLowerCase()
      for (const entry of document.querySelectorAll('.entry')) {
        entry.hidden = !entry.querySelector('a')?.textContent.toLowerCase().includes(query)
      }
    })
    target.append(input)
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
        const response = await fetch(url, { credentials: 'omit', redirect: 'error' })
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
})()
