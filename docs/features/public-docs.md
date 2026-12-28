# Public documentation templates

Two templates, **Docs** and **Reading**, are installed by `db:seed` and readable
by everyone. Search for one in the context picker and link it as Context on a
publicly shared guide. Visit its public link while signed out. **Default** selects the standard app view, including when it
overrides a template further up the tree. A disabled context is ignored.

In the app, a Template shows the page it produces instead of its source: a
thumbnail in the tree, and a live viewer with a full-size link once opened.
The viewer always renders sample content, so it looks the same whether or not a
guide uses the template. To see a real guide, use its ⋯ menu as described below.
Liquid errors appear in the viewer. Edit the Creative to see or change the source.

## Sample content

A template keeps its own sample in `data.template_sample`:

```json
{
  "title": "Coffee guide",
  "pages": [
    { "title": "Choosing beans", "body": "## Origin\n\nMarkdown text" }
  ]
}
```

Agents write it with the `template_sample` parameter of
`creative_create_service` and `creative_update_service`, together with the
layout. It may also hold one such guide per language, keyed by `en` and `ko`.
Headings in `body` become sections and the outline; ids, links and navigation
are generated. Limits: 1 to 20 pages, 64 KB, no `data:` images. Everyone who can
read the template can see it, so keep private content out. A template with no
sample, or a malformed one, shows a built-in sample in the page's language.

## Seeded templates

The seeded templates hold only the word `Docs` or `Reading`. Their Liquid ships
with the app, so an update changes the design too. Any Template containing
just that word selects the same layout. They belong to the Channel system
account. Seeding again never changes or duplicates an existing one, and does not
restore an archived one. `db:prepare` seeds only a new database: after
updating an existing installation, run `bin/rails db:seed` once (the desktop app
does this itself). Templates are left out of `sitemap.xml`.

## Menu and selection

A creative's ⋯ menu lists "View with … template" for every enabled template
on it or its ancestors, and opens the choice in a new tab without changing any
setting. It shows what the signed-in reader can read, so the guide and the
template may be private. When a reader has access to one branch only, that
branch is the guide. **Default** and templates without source are not listed.
A template is named by the text around its code block.

With several templates, the public link uses the first one: the nearest
guide's templates come first, in the order of its context bar.

The root is a directory and every immediate child is a page. Deeper links
open their containing page at the requested block. Only visible branches
appear in the outline. Archived, denied and linked placements are omitted.

For a custom layout, use a publicly readable Template containing a single
Liquid code block. A context link does not make private source public.

```liquid
{% if current.rich %}{{ current.description }}{% else %}<h1>{{ current.label | escape }}</h1>{% endif %}
{% for item in sections %}
  <section id="c-{{ item.id }}">{{ item.description }}</section>
{% endfor %}
```

Use `root`, `pages`, `current`, `previous`, `next`, `sections`, `toc`,
`labels` and `languages`. At the root, sections are page links. On a page they contain
the visible outline in reading order. Rows include `id`, `level`, `label`,
`url` and `has_children`. `current` and body rows additionally expose
`description` and `rich`. `label` is plain text shortened to 70 characters;
`rich` is true when that would lose text, structure, links or media, so
render `description` instead, as the Docs template does.
Use `escape` for text. The supported tags are if, unless, for, raw and
comment. Output is sanitized; disabled task-list checkboxes are the only
inputs kept. Invalid templates fall back to Default.

A details element with `data-action="loadCreativeTree"` and a page ID in
`data-id` fetches the linked page on first expansion and copies its
`.toc a` fragment links. The server supplies eligible page URLs.
A container with `data-action="searchCreatives"` gets a search field, named by
its `aria-label`, over the whole guide. It uses the same search as the app
(keywords, and meaning when an embedding engine is indexed), always as a
signed-out reader on public pages, and links each match to its block. Rows the pages do not
show are never listed. The endpoint is `GET /p/:public_id/-/search?q=`.
A container with `data-action="toggleTheme"` gets a light and dark switch.
A container with `data-action="copyPage"` gets a button, named by its
`aria-label`, that copies the text of the `h1` and `section` elements directly
inside `main`. Links inside `.toc` that point at a section on the page receive
`aria-current="location"` as the reader scrolls. Docs pages follow the
reader's system light or dark setting until they use the switch, which is
remembered in that browser.

## Languages

`languages` lists Korean and English with `code`, `label`, `url` and `current`.
The Docs template links the other one. The choice travels in `?locale=`, so it
survives navigation and sharing. Without it the browser language applies.
A request that states no language, such as a crawler, gets the original text.

Menus always switch. Page text switches when the translation engine is
installed and the guide owner has automatic translation on, in their profile
or on the guide. Opening a public page starts the translations it lacks, shows the
original meanwhile, and refreshes once they are ready. Each revision of a block
is translated once per language. Search also matches translated text.
Engines register through `Collavre::PublicDocs::Translations`.

A signed-in template view only shows translations that already exist, so opening
it never sends private text to the translation service.
