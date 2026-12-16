# Datumo packs

A pack is a whole capability (erasure, authentication, …) brought into an
app's model through one line. Its chapters, slices, events and scenarios
live in its package; the app's `model.ex` says which pack, at which model
version, with which settings:

```elixir
pack Datumo.TestPack,
  version: 1,
  hooks: Library.Packs.TestPack,
  subject: :member_id,
  labels: [chapter: "Cosas", "Request thing": "Pedir cosa"],
  access: ["Request thing": :member],
  except: []
```

`mix datumo.pack.install <Pack> --set name=value` writes the line and the
hooks module. Change the line by hand after that: it is the app's.

## What you see

- The pack's slices are in the model as `<namespace>/<name>`
  (`datumo.testpack/Request thing`), with `pack` and `label`. The IDE, the
  JSON model, the transports and `mix datumo.check` see them like the
  app's own.
- Its event types and tags start with its namespace
  (`datumo.testpack.ThingRequested`, `datumo.testpack.subject:s1`). Its
  events never collide with the app's.
- `labels:` names it in the app's language: the chapter (`chapter:`),
  slices, commands and events. The stored names don't change.
- `access:` serves a pack slice; without it the slice isn't served.
- `except:` leaves pack slices out.

## What you write

- The hooks: the functions in the hooks module that raise
  `Datumo.NotWritten`. They are leaves, like a decider's. `mix
  datumo.check` names the ones left. The pack calls them with
  `Datumo.Pack.hook/3`; its settings are `Datumo.Pack.settings/1`.
- Nothing inside the pack. Its deciders, read models and scenarios are the
  pack's code: don't copy or edit them. To change one, the pack's
  maintainers release a new model version; or the app takes the slice over:
  `mix datumo.pack.eject Datumo.Erasure "Request erasure"` copies its entry
  into `model.ex` (its name kept) and its leaves into the app, and leaves
  it out of the pack with `except:`. Its events stay the pack's.

## Use, supersede or eject

Decide per feature whether it is the same thing the pack does. A different
actor, scope, lifecycle, or the app's own words and rules make it a
different thing.

- **Same thing: use it.** Settings and hooks adjust the questions the pack
  already asks. Never add a hook, a setting or a `context` key to make a
  pack do a different thing.
- **Different thing: supersede it.** Model the app's own slices with the
  app's own events; leave the pack's slices out (`except:`) if they're no
  longer used. The app may still call the pack's building blocks (an
  account, a session, `Datumo.Auth.Link` for a link token).
- **Eject** only to change the pack's own behaviour for this app: the copy
  keeps the pack's events and loses its fixes.
- A new pack, or a new pack version, is for when a second app needs the
  same thing.

A pack's free-form fields (`context`) carry ids back to the app's records.
Business facts go in the app's events.

## How the app and the pack talk

A pack never names an app's events or modules. The app:

- reads the pack's events from its own views and automations, by type
  (`reads "datumo.testpack.ThingRequested"` or the event's module);
- sends the pack's commands, from its UI or its automations;
- gives the pack what it needs from the app through the hooks, or as
  command data.

## Updates

A new package release changes code only, never the model: the app's
version stays until the app raises `version:` itself. A new model version
may add slices, retire some, or ask for another hook. Before raising it,
`mix datumo.pack.diff Datumo.Erasure` lists what changes, and which slices
the app took over that it must port by hand.

To stop using a pack, `mix datumo.pack.remove Datumo.Erasure`: its line
gets `retired: <today>`, its slices become tombstones, nothing of it runs,
and the events it wrote stay readable. Keep the package as a dependency
(the store holds its events); its hooks module can go.

## Writing a pack

A pack is a package with `use Datumo.Pack` and one model module per
version. What it released doesn't change: commit `mix datumo.pack.lock`'s
files (`priv/datumo/`) before each release, and run `mix
datumo.pack.check` in its CI. A change to a released version's model or
hooks is a new version (`{2, MyPack.Model.V2, hooks: [...]}` when it asks
for another hook); a released event type never changes.

## Datumo's packs

- `datumo_erasure` (`Datumo.Erasure`): the right to erasure on the
  personal data layer. Its README says what it does and what stays with
  the app. Give the layer a `ledger:` with it.
- `datumo_auth` (`Datumo.Auth`): accounts, sign-in, sessions, API keys
  and roles. The email and password hash are personal, so it needs the
  personal data layer and `purpose :account`. Use `Datumo.Auth.Identity` as
  the model's identity, or wrap it, and put `Datumo.Auth.Plug` in the
  router.
