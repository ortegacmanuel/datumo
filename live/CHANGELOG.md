# Changelog

## 0.1.0 (2026-12-15)

The first: LiveView pages for a Datumo model (Datumo 0.7.59).

- `Datumo.Live`: what follows from `model.ex`, worked out at runtime: a
  state change's fields (no generated ones; labels, input types, a select's
  options), a view's columns and cells in the model's words, the actions a
  view's rows lead to (filled in from the row), and the navigation by
  chapter, filtered by `can?`.
- `use Datumo.Live.Page, model:, slice:`: the plumbing of a page over one
  slice through the entry point: validate as the person types, execute,
  refusals in the model's words, read from the URL's query, `watch` (no
  timers). `after_success/2` and `actions/2` are the page's to override.
- `mix datumo.live.install`: the design system and plumbing, written into
  the app and owned by it: design tokens in `app.css`, `<App>Web.UI` (the
  component contract, accessible), `<App>Web.ModelComponents` (shell, form,
  view), `<App>Web.Actor` (`on_mount`), the router's `live_session`.
- `mix datumo.live.gen.page "Title" | --all`: a thin page per served slice,
  and its route.
- `mix datumo.live.check`: every page names a served slice, every served
  slice has a page (or is listed `without_page:`), views say their shape.
