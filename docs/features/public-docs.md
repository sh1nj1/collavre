# Public documentation templates

Create a Creative of type **Template** containing the single word **Docs**.
Link it as Context on a publicly shared guide. Visit its public link while
signed out. **Default** selects the standard app view, including when it
overrides a template further up the tree. A disabled context is ignored.

The root is a directory and every immediate child is a page. Deeper links
open their containing page at the requested block. Only visible branches
appear in the outline. Archived, denied and linked placements are omitted.

For a custom layout, use a publicly readable Template containing a single
Liquid code block. A context link does not make private source public.

```liquid
<h1>{{ current.label | escape }}</h1>
{% for item in sections %}
  <section id="c-{{ item.id }}">{{ item.description }}</section>
{% endfor %}
```

Use `root`, `pages`, `current`, `previous`, `next`, `sections`, `toc` and
`labels`. At the root, sections are page links. On a page they contain
the visible outline in reading order. Rows include `id`, `level`, `label`,
`url` and `has_children`. Body rows additionally expose `description`.
Use `escape` for text. The supported tags are if, unless, for, raw and
comment. Output is sanitized. Invalid templates fall back to Default.

A details element with `data-action="loadCreativeTree"` and a page ID in
`data-id` fetches the linked page on first expansion and copies its
`.toc a` fragment links. The server supplies eligible page URLs.
A container with `data-action="searchCreatives"` filters the first
link text of each `.entry` on the current page.
