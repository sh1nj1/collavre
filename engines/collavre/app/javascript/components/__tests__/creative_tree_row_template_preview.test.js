/** @jest-environment jsdom */
import { jest } from "@jest/globals";
import { applyInlineDataset } from "../../modules/creative_inline_dataset";

async function mountRow(props) {
  await import("../creative_tree_row.js");
  const el = document.createElement("creative-tree-row");
  Object.assign(el, props);
  document.getElementById("page").appendChild(el);
  await el.updateComplete;
  return el;
}

beforeAll(() => {
  if (typeof globalThis.customElements === "undefined") {
    globalThis.customElements = window.customElements;
  }
});

beforeEach(() => {
  document.body.innerHTML = '<div id="page"></div>';
  document.getElementById("page").dataset.templatePreviewLabels = JSON.stringify({ title: "Preview", open: "Open" });
});

// Removing a row schedules one more update, which must land before teardown.
afterEach(async () => {
  document.body.innerHTML = "";
  await new Promise((resolve) => setTimeout(resolve, 0));
});

test("only template rows show a preview, following type changes", async () => {
  const el = await mountRow({ creativeId: "7", level: 1, descriptionHtml: "<p>Docs</p>" });
  expect(el.querySelector("iframe")).toBeNull();
  applyInlineDataset(el, { creative_type: "template" });
  await el.updateComplete;
  const frame = el.querySelector(".creative-tree > .template-preview iframe");
  expect(frame.getAttribute("src")).toMatch(/^\/creatives\/7\/template_preview\?v=\d+$/);
  expect(frame.title).toBe("Preview");
  expect(frame.hasAttribute("inert")).toBe(true);
  expect(el.querySelector(".template-preview a")).toBeNull();
  applyInlineDataset(el, { creative_type: "" });
  await el.updateComplete;
  expect(el.querySelector("iframe")).toBeNull();
});

test("a preset change reloads the preview without renaming the template", async () => {
  const el = await mountRow({ creativeId: "7", level: 1, creativeType: "template", descriptionHtml: "Guide" });
  const before = el.querySelector("iframe").src;
  applyInlineDataset(el, { creative_type: "template", data: { template_preset: "docs" } });
  await el.updateComplete;
  const docs = el.querySelector("iframe").src;
  expect(docs).not.toBe(before);
  // Tree and realtime payloads carry the preset at the top level.
  applyInlineDataset(el, { creative_type: "template", template_preset: "custom" });
  await el.updateComplete;
  expect(el.querySelector("iframe").src).not.toBe(docs);
});

test("a changed description reloads the frame", async () => {
  const el = await mountRow({ creativeId: "7", level: 1, creativeType: "template", descriptionHtml: "<p>Docs</p>" });
  const before = el.querySelector("iframe").src;
  el.descriptionHtml = "<p>Default</p>";
  await el.updateComplete;
  expect(el.querySelector("iframe").src).not.toBe(before);
});

test("the thumbnail opens the creative like the row", async () => {
  const visit = jest.fn();
  window.Turbo = { visit };
  const el = await mountRow({ creativeId: "7", level: 1, linkUrl: "/creatives/7", descriptionHtml: "" });
  el.dataset.creativeType = "template";
  await el.updateComplete;
  el.querySelector(".template-preview-screen").click();
  expect(visit).toHaveBeenCalledWith("/creatives/7", undefined);
  delete window.Turbo;
});

test("under the title the preview is live and links to the full page", async () => {
  const el = await mountRow({ creativeId: "7", isTitle: true, descriptionHtml: "<p>Docs</p>" });
  el.dataset.creativeType = "template";
  await el.updateComplete;
  expect(el.querySelector("iframe").hasAttribute("inert")).toBe(false);
  const link = el.querySelector(".template-preview a");
  expect(link.getAttribute("href")).toBe("/creatives/7/template_preview");
  expect(link.textContent).toBe("Open");
});

test("a row outside the page container still renders", async () => {
  delete document.getElementById("page").dataset.templatePreviewLabels;
  const el = await mountRow({ creativeId: "7", level: 1, descriptionHtml: "" });
  el.dataset.creativeType = "template";
  await el.updateComplete;
  expect(el.querySelector("iframe").hasAttribute("title")).toBe(false);
});

test("the address keeps the path the engine is mounted under", async () => {
  const page = document.getElementById("page");
  page.dataset.templatePreviewLabels = JSON.stringify({ title: "Preview", open: "Open", base: "/collavre/creatives" });
  const props = { creativeId: "7", isTitle: true, creativeType: "template", descriptionHtml: "" };
  const el = await mountRow(props);
  expect(el.querySelector("iframe").getAttribute("src")).toMatch(/^\/collavre\/creatives\/7\/template_preview\?v=/);
  expect(el.querySelector(".template-preview a").getAttribute("href")).toBe("/collavre/creatives/7/template_preview");

  delete page.dataset.templatePreviewLabels;
  page.insertAdjacentHTML("beforebegin", '<div id="creative-workspace-content" data-collavre-mount-path="/docs"></div>');
  const other = await mountRow(props);
  expect(other.querySelector("iframe").getAttribute("src")).toMatch(/^\/docs\/creatives\/7\//);
});
