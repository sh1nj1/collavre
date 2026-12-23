/** @jest-environment jsdom */
import { jest } from '@jest/globals'
import { readFileSync } from 'node:fs'

const source = readFileSync(new URL('../../../app/assets/javascripts/collavre_github/setup.js', import.meta.url), 'utf8')
const settle = () => new Promise(resolve => setTimeout(resolve, 0))
const json = (body, ok = true) => Promise.resolve({ ok, status: ok ? 200 : 500, json: () => Promise.resolve(body) })

async function openWizard(integration) {
  const steps = ['organization', 'repositories', 'markdown-sync', 'summary', 'done']
  document.body.innerHTML = `
    <div id="wizard" data-creative-id="7" data-load-repos-error="load failed"></div>
    ${steps.map(step => `<div id="step-${step}"></div>`).join('')}
    <div id="org-list"></div><div id="repo-list"></div><div id="markdown-sync-list"></div>
    <ul id="summary-repos"></ul><p id="summary-empty"></p><div id="wizard-error"></div><div id="wizard-footer"></div>
    ${['prev', 'next', 'finish', 'close'].map(name => `<button id="${name}-btn"></button>`).join('')}`
  document.getElementById('next-btn').disabled = true
  const saved = []
  global.fetch = jest.fn((url, options = {}) => {
    if (options.method === 'PATCH') {
      saved.push(JSON.parse(options.body))
      return json({ webhooks: {} })
    }
    if (url.endsWith('/integration')) return integration
    if (url.endsWith('/organizations')) return json({ organizations: [{ login: 'beta' }] })
    return json({ repositories: [{ full_name: 'beta/new', selected: false }, { full_name: 'beta/kept', selected: true }] })
  })
  new Function(source)()
  await settle()
  return saved
}

async function next() {
  document.getElementById('next-btn').click()
  await settle()
}

test('saving keeps links and sync settings of organizations that were not opened', async () => {
  const saved = await openWizard(json({
    selected_repositories: ['alpha/docs', 'beta/kept'],
    markdown_sync: { 'alpha/docs': { enabled: true }, 'beta/kept': { enabled: false } }
  }))
  document.querySelector('#org-list input').click()
  await next()
  document.querySelector('#repo-list input[value="beta/new"]').click()
  document.querySelector('#repo-list input[value="beta/kept"]').click()
  document.getElementById('prev-btn').click()
  await next()
  expect(document.querySelector('#repo-list input[value="beta/kept"]').checked).toBe(false)
  await next()
  await next()
  document.getElementById('finish-btn').click()
  await settle()

  expect(saved).toEqual([{
    repositories: ['alpha/docs', 'beta/new'],
    markdown_sync: { 'alpha/docs': true, 'beta/new': false }
  }])
})

test('an unreadable selection stops the wizard instead of starting empty', async () => {
  await openWizard(json({}, false))

  expect(document.querySelector('#org-list input')).toBeNull()
  expect(document.getElementById('next-btn').disabled).toBe(true)
  expect(document.getElementById('wizard-error').textContent).toBe('load failed')
})
