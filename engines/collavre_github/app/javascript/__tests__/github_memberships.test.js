/** @jest-environment jsdom */
import { jest } from '@jest/globals';
import '../collavre_github.js';

test('membership frame opens the dialog once across updates and closes before caching', () => {
  document.body.innerHTML = `
    <dialog id="github-memberships-dialog">
      <turbo-frame id="github-memberships"></turbo-frame>
    </dialog>`;
  const dialog = document.querySelector('dialog');
  dialog.showModal = jest.fn(() => { dialog.open = true; });
  dialog.close = jest.fn();
  const load = (element) => element.dispatchEvent(new Event('turbo:frame-load', { bubbles: true }));

  load(document.body);
  expect(dialog.showModal).not.toHaveBeenCalled();
  load(dialog.firstElementChild);
  load(dialog.firstElementChild);
  expect(dialog.showModal).toHaveBeenCalledTimes(1);
  document.dispatchEvent(new Event('turbo:before-cache'));
  expect(dialog.close).toHaveBeenCalledTimes(1);
});
