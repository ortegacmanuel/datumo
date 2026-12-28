# Changelog

## 0.1.29 (2026-12-28)

  * A boolean cell says `:yes`/`:no` from the app's screen words
    (`config :datumo_live, words: [yes: "Sí", no: "No"]`) when the model
    says none; it read only the model's old vocabulary before.
  * A page's `labels:`/`values:` reach a view's columns named by its
    rows' keys (strings, for a view read from the store); they raised
    `FunctionClauseError` before.
  * The docs send the entry point's errors (`:forbidden`,
    `:store_unavailable`, …) to `config :datumo, words:` (Datumo 0.7.109),
    which every transport reads; pages keep finding them.

## 0.1.28 (2026-12-23)

  * A home shows where its actor starts, as the model derives it
    (Datumo 0.7.90, `Model.menu/2`). The app may show fewer of them, per
    actor, in its config: `config :my_app, Datumo.Live.Home, homes:
    [admin: [views: [...], actions: [...]]]`, in its order. A home can
    leave out and reorder, never add: `mix datumo.live.check` fails on a
    title the actor doesn't start from, or an actor the model doesn't
    declare.
  * An actor's `home:` in the model is read the same way until the config
    says one, and `mix datumo.live.check` warns with the config line to
    write. `home/2` on a home page is retired: it still works, with a
    warning when the page compiles. The home page `mix
    datumo.live.install` writes says the config way.
  * Needs Datumo 0.7.90.

## 0.1.27 (2026-12-23)

  * A page says its own words for its fields: `labels:` and `values:` on
    its `use Datumo.Live.Page` line (`labels: [title: "Course"], values:
    [status: [waitlisted: "On the waitlist"]]`). They reach its forms
    (labels, a select's options), its columns and its cells, on a slice's
    page and on a screen's. A field the page doesn't name keeps the words
    it had: the model's old `vocabulary` if it has one, else its name made
    readable. `Datumo.Live.Words`; `Datumo.Live.cell/3` draws a column's
    value in them.
  * The screens' own words are the app's config: `config :datumo_live,
    words: [done: "Saved.", empty: "Nothing yet.", yes: "Yes", no: "No"]`
    (also `:submit`, `:forbidden`, `:store_unavailable`, the uploads'
    `:too_large`, `:not_accepted`, `:too_many_files`). A slice's own words
    (a scenario's `says:`, an old vocabulary) still come first.
  * `mix datumo.live.gen.page` copies the words a model still says in its
    old `vocabulary` (labels, values) onto the new page's `use` line, so an
    app can take them out of `model.ex`.

## 0.1.26 (2026-12-22)

  * A screen page lands back where the person came from (`?return_to=/…`,
    what a home's and a view's links add), as a slice's page does; it
    took itself as the origin.
  * Someone who may do nothing on a screen reads the model's `:forbidden`
    words, as on a slice's page, not a stock text.

## 0.1.25 (2026-12-22)

Needs Datumo 0.7.85 (`Datumo.Loop.leads_to/1`).

  * Screens are pages. In a model that says its screens (`screen "…"` on
    its slices, `Datumo.Live.screens?/1`), a page is a screen's:
    `use Datumo.Live.Page, model: …, screen: "My courses"`
    (`Datumo.Live.Screen`), every view on the screen and every state
    change on it together. A model with no `screen` line works as before:
    a page per served slice.
  * In place: a row's action whose state change is on the same screen
    runs there (nothing to type: at once; something to type: its form
    opens on the page, prefilled with the row's ids). One on another
    screen links to that screen's form; one offered only on another
    screen's rows isn't offered.
  * A view's own actions: a state change the view leads to through its
    arguments alone (`kind: :subject`) is the page's, shown once and
    filled from the URL (`Datumo.Live.subject_actions/4`), not each row's.
  * Carried ids: an id a page was handed (the URL's query, a row) is
    `carried: true` in its fields (`Datumo.Live.carry/2`); the installed
    components keep it in the form, hidden.
  * `Datumo.Live.pages/2` maps each slice on a screen to its screen page,
    so landing, links and the navigation find it (one entry per screen,
    named for it). No `__datumo_live_slices__` needed for a screen.
  * `mix datumo.live.gen.page --screen "Name"`; `--all` writes a page per
    screen in a model with screens.
  * `mix datumo.live.check`: every screen wants a page; a served slice on
    no screen says `no page (still served on API, MCP, CLI)`, not a problem.
  * Components (`mix datumo.live.install`): `inputs` (carried ids hidden),
    `screen`, and row actions that run in place. An app's own copy needs
    them for screen pages: copy them from the new template.

## 0.1.24 (2026-12-22)

Needs Datumo 0.7.83.

  * Experimental: a list's row links are tried first. With the app's
    `Datumo.Available` switch on for the actor, each of a view's first
    `row_cap` rows (20 by default) tries the actions it offers with what
    the row fills their form with (`Datumo.Live.try_rows/4`, from
    `Datumo.Live.Page.load/4`, so on a view's page and a home's sections):
    an action the decider would refuse for that row, or that has nothing
    to do, isn't offered there (`Datumo.Live.offered?/2`). One it can't
    tell about stays, and so do the rows past the cap. The rows are tried
    again when the view changes. Existing templates need no change: they
    already ask `offered?/2`.

## 0.1.23 (2026-12-22)

Needs Datumo 0.7.83.

  * Experimental: "Available now" on the home. With the app's
    `Datumo.Available` switch on for the actor, the home's actions are
    tried first and kept up to date while the page is open
    (`Model.watch_available/2`): an action the decider would refuse, or
    has nothing to do for, goes; one it would accept or can't tell about
    yet stays. With `show_refused: true` the refused ones are in
    `@datumo.refused`, each with `says`, and the generated home shows them
    greyed out (`message :refused` in the vocabulary says the default
    words). The first render works the list out too, so nothing comes and
    goes as the page connects. With the switch off the home is as before;
    existing homes need no change (they don't show the refused ones).

## 0.1.22 (2026-12-21)

Needs Datumo 0.7.78.

  * Which state changes a view's rows lead to is the model's rule now
    (`Datumo.Loop.row_actions/4`); `Datumo.Live.actions/5` keeps its answers
    and adds each one's label and path.
  * `mix datumo.live.check` no longer warns about a view whose rows don't
    come back to a view showing the change: `mix datumo.verify` does
    (`:loop`). The page checks (landings, `after_success/2`, fields) stay.

## 0.1.21 (2026-12-21)

Needs Datumo 0.7.77.

  * The landing rule is the model's now (`Datumo.Loop.landing/4`).
    `Datumo.Live.Landing.derive/1` keeps its name and its answers: it tells
    the core rule which views have a page whose route fills and which ones
    the `return_to` page shows (the home's views when it is the home).
    `path/2`, `fill/2`, `shows?/3` and `outcomes/2` stay. No page changes.

## 0.1.20 (2026-12-20)

Needs Datumo 0.7.74.

  * **Fix: a form submitted with a field left unchosen says it's missing.**
    A radio group (or a checkbox group without a hidden empty input) with
    nothing chosen sends no field at all, so its «missing» error never
    showed: a form whose other fields were right did nothing. On submit,
    the fields are now checked first on every page, not only on pages with
    uploads, and every field the form sent nothing for counts as given
    (empty), so it says it's missing with the rest. While choosing, nothing
    changes.

## 0.1.19 (2026-12-20)

Needs Datumo 0.7.74.

  * **Fix: a form submitted without its file says the file is missing.**
    With `uploads:`, a submit without a file left the upload's fields out
    of the form, so their «missing» error never showed: a form whose other
    fields were right did nothing, and one with other errors showed only
    those. On submit, an upload with no file now gives its fields empty, so
    they say they're missing with the rest. While choosing, nothing
    changes.

## 0.1.18 (2026-12-19)

Needs Datumo 0.7.74.

  * **A page can take a file.** `use Datumo.Live.Page, …, uploads: [name:
    [accept: …, max_file_size: …, fills: [:field, …]]]`: the upload is set
    up on mount (one file), a chosen file counts as given for the fields it
    fills, what's wrong with it is in `@datumo.upload_errors[name]` in the
    model's words (`message :too_large`, `:not_accepted`, …) else
    Datumo's, `"cancel-upload"` drops it, and on submit, once the rest of
    the form is right, the page's new leaf `store(name, file, socket)`
    keeps it and gives the command its fields (`{:ok, %{…}}`) or refuses
    (`{:error, reason}`). A form that isn't right yet keeps the file chosen
    and keeps nothing.
  * `mix datumo.live.check` counts an upload's `fills:` as fields the page
    asks for.

## 0.1.17 (2026-12-19)

Needs Datumo 0.7.74.

  * **A page that composes a view is where that view lands.** A LiveView
    that lists views in `__datumo_live_slices__/0` (it shows them inside
    its own page) now counts as their page for the landing after a state
    change, and for the check's loop warnings: `Datumo.Live.places/2`, the
    router's pages and those composed views, a view's own page first. A
    controller's slices don't count (a print sheet or a file isn't a place
    to land), and the navigation and row actions keep to `pages/2`.

## 0.1.16 (2026-12-18)

Needs Datumo 0.7.74.

  * `mix datumo.live.check` finds the scenario a state change's landing is
    checked with as the model's tests run it (`Datumo.Model.Test.check/4`):
    a decision refused for a value another subject holds (`unique: true`)
    no longer looks like a success, and only a scenario that passes counts.

## 0.1.15 (2026-12-18)

Needs Datumo 0.7.73.

  * **After success, a page lands where the change shows** (the loop), never
    on the form again. By default (`Datumo.Live.Landing`): back to
    `return_to` when that page (or the home, by its views) shows what the
    action did; else the first page that does, its route filled in by name
    from the events and the command, own chapter first; else back where the
    person came from; else the home. A page the actor may read wins; an
    action that can give the caller a role (accepting an invitation) lands
    on the page for that role, which mounts with the actor read again.
    **A form reached without `return_to` used to render again; now it
    navigates.** A refusal or an invalid field still keeps the form.
  * `landing(events, socket)`, a page's new leaf: where to go, as a place in
    the model: `{:view, "Title", values}`, `:origin`, `:home`, or
    `{:path, "/…"}`. `after_success/2` still works and still can be
    overridden, but the check can't see where it goes: prefer `landing/2`.
  * `mix datumo.live.check` warns on open loops (`Datumo.Live.Check`): a
    state change's page that, after its first scenario that succeeds, lands
    on the home or a path instead of a page showing the change; a page with
    its own `after_success/2`; a view whose row actions come back to it
    though it doesn't show what they did.
  * It also warns when a page that picks its fields by hand has an input
    the command doesn't have or leaves one out, or shows a field the view
    doesn't have or leaves one out (from the page's source: a heuristic).
    Pages that go over the model's fields aren't held to anything.
  * `without_page` says why: `[api: [...], legacy: [...]]` (served only
    through the API, MCP or code; a screen of the app's own, not a page
    yet). The check prints the `legacy` count, the **loop debt**. A flat
    list still works, with a warning.

## 0.1.14 (2026-12-18)

  * The door to an actor's area: `Datumo.Live.Area`, an `on_mount` for
    the area's `live_session`, after the one that assigns `:actor`
    (`on_mount: [MyAppWeb.Actor, {Datumo.Live.Area, :admin}]`). It lets in
    whoever the model would let call a slice with that access, as the
    model's identity says, and sends anyone else away: someone signed in
    as another actor to the home, nobody to the sign-in page (`sign_in:`,
    `/sign-in` by default), each with the model's words (`message
    :area_elsewhere`, `message :area_sign_in`) or a default. The model is
    the page's; an area with the app's own LiveViews names it
    (`{Datumo.Live.Area, {:admin, model: MyApp.Model}}`). Each page still
    asks the model for its own slice.

## 0.1.13 (2026-12-18)

  * An actor's area: `mix datumo.live.gen.page "Title"` puts the page in
    the `live_session` named after the slice's `access` when the router has
    one (`live_session :admin`, under `scope "/admin"`), as `--in admin`
    would; otherwise in the installer's block, as before. An app with a
    part per actor (an exporter's panel, an admin area, each with its own
    checks) gets its pages placed with no flag, and the router stays the
    one place that says which actors have an area.

## 0.1.12 (2026-12-18)

  * A view's table and card don't show its ids. `@datumo.columns` are the
    fields a person reads (`Datumo.Live.columns/3`): every field of the
    view's shape but `id` and `*_id`, which name things for the system.
    Rows still carry them, and a row's actions still use them: the new
    `@datumo.view_fields` (`Datumo.Live.view_fields/3`) are all the view's
    fields, and `Datumo.Live.actions/5` takes those. Before, an id had to be
    a column for its row's actions to appear, so tables showed raw ids.
    A view whose rows need a reference a person can read says one in its
    shape (a name, a code). An app's own template that passed
    `@datumo.columns` to `actions/5` passes `@datumo.view_fields` instead.

## 0.1.11 (2026-12-17)

  * A page's and a home's `@datumo` say who is calling (`:caller`, the
    socket's `:actor`), and document where the page is (`:here`, its path
    and query, there since 0.1.1): what an app's shell needs to draw its own
    frame around a page (an account menu, the section it's in) without
    each page passing more than `@datumo`.

## 0.1.10 (2026-12-17)

  * `mix datumo.live.gen.page --in <session>` finds a `live_session` whose
    opening `mix format` wrapped over several lines (`live_session :admin,`
    then `on_mount: [...] do`), and one that's still empty. Before, it said
    the router had no such block.

## 0.1.9 (2026-12-17)

  * A row's action leads to its page wherever the router put it: under an
    area (`/admin/…`) or with route parameters (`/products/:product_id/order`,
    filled in from the row). `Datumo.Live.actions/5` takes the router's pages
    (`pages/2`); pages and homes pass them. Before, an action always led to
    the slice's default path (`/place-order`), which an app with areas
    doesn't have.
  * `mix datumo.live.gen.page "Title" --in admin --path "/companies/:company_id"`
    puts a page in one of the app's own `live_session`s (an area with its
    own checks), relative to the scope around it, instead of the block the
    installer adds; such a page doesn't need that block.
  * `install` into an app that already has its pieces: a module the app
    defines at another path (its own `<App>Web.UI`, say) isn't written a
    second time; the tokens leave out the properties the app's CSS already
    defines (its fonts and colours win instead of being overridden by a
    later `@theme`); and an `<App>Web.Actor` of the app's without
    `on_mount/4` gets a warning, since the pages mount it.

## 0.1.8 (2026-12-15)

  * Requires `datumo ~> 0.7.64`: since 0.1.5 a view's row actions read its
    next step (`Datumo.Model.next_steps/2`, Datumo 0.7.64), which 0.1.5 to
    0.1.7 allowed an older Datumo without.

## 0.1.7 (2026-12-15)

  * `datumo.live.check` counts the slices the account pages serve: the
    `AccountController` that `install --auth` writes lists them
    (`__datumo_live_slices__/0`), so open sign-up or version 2's public
    slices no longer ask for a LiveView page. An app from 0.1.6: delete its
    `account_controller.ex` and run `mix datumo.live.install --auth` again,
    or add the function by hand.

## 0.1.6 (2026-12-15)

  * `install --auth` writes a person's account pages beside sign-in, as the
    app's own `AccountController` and `AccountHTML`:
    * sign-up (`/sign-up`), when the model lets anyone register ("Register
      account": `:public`, and `sign_up:` isn't `:invite_only`): the
      account is made, then signed in;
    * with datumo_auth's model version 2: accepting an invitation
      (`/invitation/:token`), a forgotten password (`/forgot-password`, the
      same answer whether or not the email has an account, then
      `/reset/:token`), and `/account` (a new password, signing out on
      every other device). `AccountController.link/2` makes a mail's links:
      the pack's `link/2` hook delegates to it.
    A mail's link only shows a page (GET); its button does the work (POST).
  * The sign-in page links to them, and shows the flash ("Your account is
    ready: sign in"). The bar has an "Account" link with version 2, and
    shows who is signed in on controller pages too (the root layout passes
    `assigns[:datumo_auth]`).
  * With model version 2, `install --auth` serves the slices the account
    pages call (`access:` on the pack line: "Accept invitation", "Request
    password reset", "Reset password" `:public`; "Change password",
    "Revoke sessions" `:signed_in`), when the pack line doesn't say, and
    writes the `link/2` hook while it's still the stub.
  * **An app from before** keeps its sign-in page and bar (they're its
    own): delete `session_html.ex` and `account_bar.ex` before `mix
    datumo.live.install --auth` to have them written again, and add
    `|| assigns[:datumo_auth]` to the root layout's `actor={…}`.

## 0.1.5 (2026-12-15)

  * A state change is offered on a view's rows when the actor may call it
    and the rows carry every id its command takes (generated ones aside);
    before, any one shared id was enough. A view that declares a next step
    reaches across chapters (the view's own first); one without keeps to
    its chapter, as before.
  * A view's next step: the state changes its scenarios name as next steps
    are offered only on the rows that lead to them
    (`Datumo.Live.offered?/2`); the others on every row. In a list the next
    step is each row's action, not a column.
  * **An app from before**: its `ModelComponents` is its own; add
    `:if={Datumo.Live.offered?(a, row)}` to the row action's button.
    `mix datumo.live.check` warns when a view has a next step and the
    components don't.
  * `mix datumo.live.check` no longer crashes on the home page.

## 0.1.4 (2026-12-15)

  * Before sign-in, in development, fake accounts a click away: `mix
    datumo.live.install` writes `Actor`, `DevSessionController` and
    `AccountBar` (the bar at the top, in the root layout), and the
    `/dev/as/<name>` route. An account per access the model names
    (`Datumo.Live.Dev`), or the app's own (`actors:` in `config/dev.exs`).
    The `dev_actor:` config of the earlier `Actor` is gone from new apps.
  * `--auth` replaces those three with their signed-in versions while
    they're as written, and keeps (and names) the ones changed.
  * The files the tasks write are formatted with the app's formatter.

## 0.1.3 (2026-12-15)

  * `mix datumo.live.install --auth`: people sign in, with datumo_auth in
    the model. It writes the app's own `Actor` (the session's account),
    the sign-in page (`SessionController`, `SessionHTML`), the bar at the
    top (`AccountBar`: sign in or out), `Datumo.Auth.Plug` in the
    `:browser` pipeline, and in development an account per role in
    `config/dev.exs`, real accounts of the model a click away
    (`/dev/as/<name>`, registered and given their roles the first time).
    The pack line gets `session: "auth_token"` when it has no `session:`.

## 0.1.2 (2026-12-15)

  * The home is the model's (Datumo 0.7.61, now required): who it's for and
    what it holds come from `Model.menu/2`, the model's `actors` and each
    one's `home:` (or the default). `Datumo.Live.home/4` returns the menu
    with only the slices the router has pages for; a home page's `home/2`
    gets that menu and may still choose.
  * Someone who is several actors lands on the first one's home; the
    navigation links each (`/?as=admin`, named for the actor), and an action
    chosen there comes back to that home. The home's header names the actor.

## 0.1.1 (2026-12-15)

  * A home, where each actor starts and comes back to after a choice
    (`Datumo.Live.Home`, `mix datumo.live.gen.page --home`, at `/`): the views
    it may read that need nothing from the URL (or that `scope/1` fills from
    the actor), each kept up to date with the choices its rows open, and the
    state changes it may start that aren't about a row. Nobody signed in
    finds the app's landing, its `:public` slices. A home says its own per
    actor in `home/2`; the model still decides access. `Datumo.Live.home/3`
    is the default, `pages/2` the router's pages.
  * Back where you chose: a row's action, and a home's, links with
    `return_to`; after it's done the page goes back there (`after_success/2`).
    Only a path of the app is followed.
  * The navigation starts with the home (`message :home` names it).
  * A view's string value in the vocabulary's words (`label :status, …,
    values: [waitlisted: "On the waitlist"]`).
  * Several views on one page: the rows' and the refusal's ids are per view
    (`<slug>-rows`, `<slug>-refusal`). An app written by 0.1.0 changes its
    own files to use a home: these ids in `ModelComponents.view/1`, and
    `:if={chapter.chapter}` on the heading in `UI.nav/1` (the home's entry
    has none).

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
