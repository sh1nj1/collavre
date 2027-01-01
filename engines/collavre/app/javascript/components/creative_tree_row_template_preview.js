import { html, nothing } from "lit";
import { collavreMountPath } from "../lib/utils/creative_link_url";

// A Template creative is judged by the page it produces, so its row shows that
// page. Labels and the mounted address live on the page container (creatives/index.html.erb).
const LABELS_SELECTOR = "[data-template-preview-labels]";

function labels(row) {
  const holder = row.closest(LABELS_SELECTOR);
  return holder ? JSON.parse(holder.dataset.templatePreviewLabels) : {};
}

// A saved description changes the address, which reloads the frame.
function version(text) {
  let hash = 0;
  for (const char of text || "") hash = (hash * 31 + char.codePointAt(0)) | 0;
  return hash >>> 0;
}

// In the tree the page is a thumbnail whose surface opens the creative, like
// the rest of the row. Under the title it is live, with a full-size link. The
// server sanitizes the page the same way as the public one.
export function renderTemplatePreview(row, onClick = nothing) {
  if (row.creativeType !== "template" || !row.creativeId) return nothing;
  const { title, open, base = `${collavreMountPath()}/creatives` } = labels(row);
  const url = `${base}/${encodeURIComponent(row.creativeId)}/template_preview`;
  return html`
    <div class="template-preview" @click=${onClick}>
      <div class="template-preview-screen">
        <iframe src=${`${url}?v=${version((row.templatePreset || "") + row.descriptionHtml)}`} title=${title ?? nothing} loading="lazy"
                ?inert=${!row.isTitle}></iframe>
      </div>
      ${row.isTitle ? html`<a href=${url} target="_blank" rel="noopener">${open}</a>` : nothing}
    </div>
  `;
}
