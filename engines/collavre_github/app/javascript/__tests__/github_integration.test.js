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
    json: async () => ({ connected, all_repositories: repos, selected_repositories: connected ? repos : [] })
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
