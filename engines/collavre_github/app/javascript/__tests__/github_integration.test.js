/** @jest-environment jsdom */
import { jest } from '@jest/globals';
import { waitFor } from '@testing-library/dom';
import '../collavre_github.js';

const originalFetch = globalThis.fetch;
afterEach(() => {
  globalThis.fetch = originalFetch;
  document.body.replaceChildren();
  document.body.classList.remove('no-scroll');
});

test.each([true, false])('repository controls respect the current user connection (connected=%s)', async (connected) => {
  document.body.innerHTML = `
    <button id="github-integration-btn" data-creative-id="42"></button>
    <div id="github-integration-modal">
      <div id="github-wizard-error"></div>
      <div id="github-integration-status"></div>
      <div id="github-existing-connections"><ul id="github-existing-repo-list"></ul></div>
      <button id="github-login-btn"></button>
      <button id="github-prev-btn"></button>
      <button id="github-next-btn"></button>
      <button id="github-finish-btn"></button>
    </div>`;
  const repos = ['example/project'];
  globalThis.fetch = jest.fn().mockResolvedValue({
    ok: true, json: async () => ({ connected, all_repositories: repos, selected_repositories: connected ? repos : [] })
  });
  document.dispatchEvent(new Event('turbo:load'));
  document.querySelector('#github-integration-btn').click();

  const label = await waitFor(() => {
    const item = document.querySelector('#github-existing-repo-list .integration-choice--repository');
    expect(item?.textContent).toBe(repos[0]);
    return item;
  });
  expect(label.classList.contains('integration-choice--readonly')).toBe(!connected);
  expect(Boolean(label.querySelector('input[type="checkbox"]'))).toBe(connected);
  expect(document.querySelector('#github-next-btn').style.display).toBe(connected ? 'block' : 'none');
});

const settle = () => new Promise(resolve => setTimeout(resolve, 0));

function renderPage() {
  document.body.innerHTML = `
    <button id="github-integration-btn" data-creative-id="42"></button>
    <div id="github-integration-modal">
      <div id="github-wizard-error"></div>
      <div id="github-integration-status"></div>
      <div id="github-existing-connections"><ul id="github-existing-repo-list"></ul></div>
      <div id="github-organization-list"></div>
      <div id="github-repository-list"></div>
      <button id="github-login-btn"></button>
      <button id="github-delete-btn"></button>
      <button id="github-resync-btn"></button>
      <button id="github-prev-btn"></button>
      <button id="github-next-btn"></button>
      <button id="github-finish-btn"></button>
    </div>`;
  document.dispatchEvent(new Event('turbo:load'));
}

const element = id => document.getElementById(`github-${id}`);
const json = body => ({ ok: true, headers: new Headers(), json: async () => body });

test('error answers are reported, not read as an empty account', async () => {
  renderPage();
  let failing = '/integration';
  globalThis.fetch = jest.fn(async url => {
    if (url.includes(failing)) return { ok: false, status: 500, json: async () => ({ error: 'boom' }) };
    if (url.includes('/integration')) return json({ connected: true, selected_repositories: [] });
    return json({ organizations: [{ login: 'acme' }] });
  });
  element('integration-btn').click();
  await settle();
  expect(element('wizard-error').textContent).not.toBe('');

  failing = '/organizations';
  element('integration-btn').click();
  await settle();
  expect(element('organization-list').textContent).toBe('');
  expect(element('wizard-error').textContent).not.toBe('');

  failing = '/repositories';
  element('integration-btn').click();
  await settle();
  element('organization-list').querySelector('input').dispatchEvent(new Event('change'));
  element('next-btn').click();
  await settle();
  expect(element('repository-list').textContent).toBe('');
  expect(element('wizard-error').textContent).not.toBe('');
});

test('an unchecked linked repository stays unchecked when its list is shown again', async () => {
  renderPage();
  globalThis.fetch = jest.fn(async url => {
    if (url.includes('/integration')) return json({ connected: true, selected_repositories: ['acme/app'] });
    if (url.includes('/organizations')) return json({ organizations: [{ login: 'acme' }] });
    return json({ repositories: [{ full_name: 'acme/app', selected: true }] });
  });
  const repository = () => element('repository-list').querySelector('input');
  element('integration-btn').click();
  await settle();
  element('next-btn').click();
  await settle();
  element('organization-list').querySelector('input').dispatchEvent(new Event('change'));
  element('next-btn').click();
  await settle();
  expect(repository().checked).toBe(true);
  repository().click();
  element('next-btn').click();
  element('prev-btn').click();
  await settle();
  expect(repository().checked).toBe(false);
});

test('resync disappears with the last repository', async () => {
  renderPage();
  globalThis.fetch = jest.fn(async (url, options) => {
    if (url.includes('/organizations')) return json({ organizations: [] });
    return json({ connected: true, selected_repositories: options?.method === 'DELETE' ? [] : ['acme/app'] });
  });
  element('integration-btn').click();
  await settle();
  expect(element('resync-btn').style.display).toBe('inline-flex');
  element('existing-repo-list').querySelector('input').click();
  element('delete-btn').click();
  document.querySelector('.modal-dialog-footer .modal-dialog-btn:last-child').click();
  await settle();
  expect(element('delete-btn').style.display).toBe('none');
  expect(element('resync-btn').style.display).toBe('none');
});

test('a login refreshes only the page on screen', async () => {
  renderPage();
  renderPage();
  globalThis.fetch = jest.fn().mockResolvedValue(json({ connected: false }));
  element('integration-btn').click();
  await settle();
  globalThis.fetch.mockClear();
  const message = () => window.dispatchEvent(new MessageEvent('message', { origin: window.location.origin, data: { type: 'githubConnected' } }));
  message();
  await settle();
  expect(fetch).toHaveBeenCalledTimes(1);

  document.body.replaceChildren();
  document.dispatchEvent(new Event('turbo:load'));
  message();
  expect(fetch).toHaveBeenCalledTimes(1);
});
