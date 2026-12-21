/** @jest-environment jsdom */
import { jest } from '@jest/globals';
import { waitFor } from '@testing-library/dom';
import '../collavre_slack.js';

const originalFetch = globalThis.fetch;
afterEach(() => {
  globalThis.fetch = originalFetch;
  document.body.replaceChildren();
  document.body.classList.remove('no-scroll');
});

test('Slack requires a channel before advancing and hides refresh on the summary', async () => {
  document.body.innerHTML = `
    <button id="slack-integration-btn" data-creative-id="42"></button>
    <div id="slack-integration-modal">
      <div id="slack-wizard-error"></div>
      <div id="slack-integration-status"></div>
      <button id="slack-login-btn"></button>
      <div id="slack-add-channel-section"><button id="slack-add-channel-btn"></button></div>
      <div id="slack-channel-list"></div>
      <div id="slack-channel-summary"></div>
      <button id="slack-refresh-btn"></button>
      <button id="slack-prev-btn"></button>
      <button id="slack-next-btn"></button>
      <button id="slack-finish-btn"></button>
    </div>`;
  globalThis.fetch = jest.fn().mockResolvedValue({
    json: async () => ({ connected: true, channels: [{ id: 'C1', name: 'general' }] })
  });
  document.dispatchEvent(new Event('turbo:load'));
  document.querySelector('#slack-integration-btn').click();
  await waitFor(() => expect(document.querySelector('#slack-add-channel-section').style.display).toBe('block'));

  const next = document.querySelector('#slack-next-btn');
  const refresh = document.querySelector('#slack-refresh-btn');
  expect(next.style.display).toBe('none');
  document.querySelector('#slack-add-channel-btn').click();
  expect(refresh.style.display).toBe('block');
  expect(next.disabled).toBe(true);
  document.querySelector('.slack-channel-item').click();
  expect(next.disabled).toBe(false);
  next.click();
  expect(document.querySelector('#slack-channel-summary').textContent).toBe('#general');
  expect(refresh.style.display).toBe('none');
  expect(document.querySelector('#slack-finish-btn').style.display).toBe('block');
});
