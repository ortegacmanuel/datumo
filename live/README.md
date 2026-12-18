# datumo_live

LiveView pages for a [Datumo](https://hexdocs.pm/datumo) model. Install it,
and the app has a working frontend at once: a page for every slice it
serves, navigation by chapter, forms from commands, tables from views,
refusals in the model's words. Then make it yours.

## The line it holds

**What follows mechanically from `model.ex` is worked out at runtime; how it
looks is the app's from the first day.**

  * `model.ex` says the facts: fields, labels and values (`vocabulary`),
    refusal messages, a view's shape (`returns:`, `fields:`), access.
  * `Datumo.Live` turns them into fields, columns, cells, actions and
    navigation when a page renders, so a model change reaches the pages
    with no edit.
  * The design system and the pages are files in the app, written once and
    never overwritten: tokens in `app.css`, `<App>Web.UI`,
    `<App>Web.ModelComponents`, one thin LiveView per page.

## Use

    # mix.exs
    {:datumo_live, "~> 0.1"}

    mix datumo.live.install
    mix datumo.live.gen.page --all
    mix datumo.live.check

Then:

  1. Who is calling: an account, `%{account_id:, roles:}`. Before sign-in,
     in development, a fake one chosen in the bar at the top (one per
     access the model names); with datumo_auth in the model, `mix
     datumo.live.install --auth` and people sign in, with nothing else
     changing. Datumo's guide «People and sign-in» has the path.
  2. The look: change the tokens in `assets/css/app.css` and the components
     in `<App>Web.UI`, by hand or with an agent. Pages use only those.
  3. Keep building the model: a new slice with `access` gets its page with
     `mix datumo.live.gen.page "Title"`; `mix datumo.live.check` in CI says
     when one is missing or a page names a slice that's gone.

A page is a leaf: its `render/1` (layout, anything special) and, when it
needs them, `landing/2` (where to go after an action, as a place in the
model) and `actions/2`. After an action a page lands where the change
shows, never on the form again (`Datumo.Live.Landing`), and
`mix datumo.live.check` warns when it can't. See `Datumo.Live.Page`.
