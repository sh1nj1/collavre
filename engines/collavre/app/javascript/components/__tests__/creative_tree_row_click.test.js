/**
 * The whole row is the click target, not only its text: a row whose title is
 * one link can still be entered (tree view) or edited (document view).
 */
import { jest } from '@jest/globals'

let edits

beforeAll(async () => {
  if (typeof globalThis.customElements === "undefined") {
    globalThis.customElements = window.customElements;
  }
  globalThis.CustomEvent = window.CustomEvent;
  await import("../creative_tree_row.js");
});

beforeEach(() => {
  window.Turbo = { visit: jest.fn() };
  jest.spyOn(window, "getSelection").mockReturnValue({ isCollapsed: true });
  edits = jest.fn();
});

afterEach(() => {
  jest.restoreAllMocks();
  delete window.Turbo;
  document.body.innerHTML = "";
});

async function mountRow(props = {}, { documentView = false } = {}) {
  const root = document.createElement("div");
  root.classList.toggle("creative-document-view", documentView);
  document.body.appendChild(root);
  const el = document.createElement("creative-tree-row");
  Object.assign(el, {
    creativeId: "8", canWrite: true, linkUrl: "/creatives/8",
    descriptionHtml: '<a href="#elsewhere">All link</a>', ...props
  });
  root.appendChild(el);
  await el.updateComplete;
  el.addEventListener("creative-edit-click", edits);
  return el;
}

const PROGRESS = `<div class="creative-row-end"><span class="progress-toggle-wrap progress-toggle-saving"></span>
  <div class="popup-menu"><p class="cron">Every day</p></div></div>`;

test.each([
  ["row", ".creative-row"],
  ["row start", ".creative-row-start"],
  ["indentation", ".tree-line"],
])("tree view: a click on the empty %s enters a row whose title is a link", async (_name, selector) => {
  const el = await mountRow({ level: 2 });

  el.querySelector(selector).click();

  expect(window.Turbo.visit).toHaveBeenCalledTimes(1);
  expect(window.Turbo.visit).toHaveBeenCalledWith("/creatives/8", undefined);
  expect(edits).not.toHaveBeenCalled();
});

test("document view: a click on the empty row opens the editor", async () => {
  const el = await mountRow({}, { documentView: true });

  el.querySelector(".creative-row").click();

  expect(edits).toHaveBeenCalledTimes(1);
  expect(window.Turbo.visit).not.toHaveBeenCalled();
});

test("the title row edits in document view and does nothing in tree view", async () => {
  const documentTitle = await mountRow({ isTitle: true }, { documentView: true });
  documentTitle.querySelector(".creative-row").click();
  expect(edits).toHaveBeenCalledTimes(1);

  const treeTitle = await mountRow({ isTitle: true });
  treeTitle.querySelector(".creative-row").click();
  expect(edits).toHaveBeenCalledTimes(1);
  expect(window.Turbo.visit).not.toHaveBeenCalled();
});

test.each([[false, false], [true, false], [true, true]])(
  "links and the controls at the row end keep their own click (document view %s, title %s)",
  async (documentView, isTitle) => {
    const el = await mountRow({ progressHtml: PROGRESS, isTitle }, { documentView });

    el.querySelector('a[href="#elsewhere"]').click();
    el.querySelector(".cron").click();
    // A saving toggle lets the pointer through to the area behind it.
    el.querySelector(".creative-progress-area").click();

    expect(edits).not.toHaveBeenCalled();
    expect(window.Turbo.visit).not.toHaveBeenCalled();
  }
);

test("tree view: media controls do not enter the row", async () => {
  const el = await mountRow({ descriptionHtml: '<video controls></video>' });

  el.querySelector("video").click();

  expect(window.Turbo.visit).not.toHaveBeenCalled();
});

test.each(["row", "ancestor"])("%s select mode: the row stays put and its checkbox still toggles", async (mode) => {
  const el = await mountRow({ selectMode: mode === "row" });
  if (mode === "ancestor") el.parentElement.setAttribute("data-select-mode-active", "");

  el.querySelector(".creative-row").click();
  const link = new window.MouseEvent("click", { bubbles: true, cancelable: true });
  el.querySelector('a[href="#elsewhere"]').dispatchEvent(link);
  const checkbox = el.querySelector(".select-creative-checkbox");
  checkbox.click();

  expect(window.Turbo.visit).not.toHaveBeenCalled();
  expect(link.defaultPrevented).toBe(true);
  expect(checkbox.checked).toBe(true);
});
