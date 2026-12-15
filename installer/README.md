# datumo_new

`mix datumo.new`: a new [Datumo](https://hex.pm/packages/datumo) app, with
the infrastructure every Datumo app needs and an empty event model.

```
mix archive.install hex datumo_new
mix datumo.new library
cd library && mix setup && mix test
```

The app has the FACT event store, `lib/library/model.ex` (empty), an
identity to start from, the scenarios and the architecture rules as tests,
an empty events lock, and CI. With Phoenix (the default), Phoenix's files
come from `mix phx.new library --no-ecto --no-mailer --no-dashboard`, so the
`phx_new` archive must be installed too; `--no-phoenix` makes a supervised
app without it. `Datumo.Web` and `Datumo.MCP` serve the model over HTTP
(`--no-web`, `--no-mcp`). With Phoenix, the app has pages over its model
(datumo_live: a page per slice, a home per actor, fake accounts in
development; `--no-live`), and `--auth admin,member` starts it with sign-in
(datumo_auth with these roles, datumo_mail, the account pages). See `mix
help datumo.new`.

Slices then come in through Datumo's generators:

```
mix datumo.gen.state_change "Add book" --chapter "Lending" \
  --command "AddBook book_id:string title:string" \
  --event "BookAdded book_id:string:tag title:string" \
  --access member
mix datumo.live.gen.page "Add book"
mix datumo.leaves "Add book"
mix datumo.done "Add book"
```

`datumo_new` is released with Datumo, with the same version: the app it
makes depends on that Datumo.

## Working on it

It lives in Datumo's repository, under `installer/`. `mix test` checks the
templates and the changes to a `phx.new` app; `mix test --include
integration` makes whole apps (with Phoenix, without, without transports)
against the Datumo next to it, and runs their tests (minutes, network).

```
mix datumo.new /tmp/shelf --datumo-path ..    # try it without the archive
mix archive.build && mix archive.install      # or install it from here
```

An installed `datumo_new` archive wins over this project's task, even here:
with one installed, `mix datumo.new` runs the archive's version (`mix
archive` lists them). Update it (`mix archive.install hex datumo_new`), or
run this project's: `mix run --no-start -e 'Mix.Tasks.Datumo.New.run(["/tmp/shelf", "--datumo-path", ".."])'`.
