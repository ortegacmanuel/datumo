# Capabilities

A capability is what an app's code uses to reach outside the app: sending
mail, storing files, sending an SMS, calling an LLM. One implementation of it
is an **adapter** (Lettermint, Resend, S3…).

| | Core | Pack | Capability |
|---|---|---|---|
| What | What every app needs to run its model: store, runtime, transports, health, release | Domain: chapters, slices, events, hooks | A way out of the app: a vendor API, files, a process |
| Writes events | yes | yes, in its namespace | never |
| In `model.ex` | — | one `pack` line | **nothing** |
| Differs per environment | — | no | yes (a test adapter, a dev adapter, the real one) |
| Copied into the app | — | can be ejected | never |

A pack may need a capability (`datumo_auth` v2 needs mail). A capability
never needs a pack.

## Using one

Nothing goes in `model.ex`: the model says how the domain works, not which
outside systems the code uses. Datumo works out what the app uses from:

- the code: a call to a capability in an automation's processor, or anywhere
  in the app's modules;
- the packs: each pack version lists what it `requires:`.

```
mix datumo.capabilities
```

lists them, who needs each one, and whether it's configured here.

Install the package and configure it:

```
mix igniter.install datumo_mail          # or add the dep yourself, then:
mix datumo.capability.install Datumo.Mail
```

The installer writes `config :<app>, Datumo.Mail` in `config/dev.exs`,
`config/test.exs` and `config/runtime.exs` (prod), and prints the variables
the server needs. Secrets are always `{:env, "NAME"}`:

```elixir
# config/runtime.exs
if config_env() == :prod do
  config :my_app, Datumo.Mail,
    adapter: {:env, "MAIL_ADAPTER"},
    api_key: {:env, "MAIL_API_KEY"},
    from: {:env, "MAIL_FROM"}
end
```

Call it only from an automation's `work/1` (or a transport). Deciders and
views are pure: `mix datumo.check` fails when one calls a capability. Call
it directly (`Datumo.Mail.deliver(...)`), not through `apply/3` or a module
in a variable, or Datumo can't see the call.

## Checks

| When | What | Fails on |
|---|---|---|
| `mix datumo.check` | the app's code and packs | a capability used and not configured in this environment; one called from a decider or a view; a pack requiring a contract the installed capability doesn't have |
| preflight (before the app starts) | config and variables, no network | used without config; a variable it needs unset; the capability's own `preflight/1` errors. Configured **off** (a drill turns mail off) only warns: what needs it waits |
| `/up` | `live?/1` only | a capability holding local state the app can't serve without. An outside service never gates `/up`: an outage would roll back a good deploy |
| `Datumo.Health.status/1` | each one's `status/1` | never: shown |
| `bin/<app> eval 'Datumo.Capability.check(MyApp.Model)'` | each one's `checks/2`, may use the network (DNS, TLS, a test send) | printed for an operator |

## Writing one

```elixir
defmodule Acme.Pdf do
  use Datumo.Capability,
    name: "acme.pdf",
    contract: 1,
    config: [renderer: :module, api_key: :secret, timeout: {:integer, 15_000}],
    env: [PDF_API_KEY: :secret],
    dev: [renderer: Acme.Pdf.Local],
    test: [renderer: Acme.Pdf.Test],
    prod: [renderer: Acme.Pdf.Cloud, api_key: {:env, "PDF_API_KEY"}],
    drill: []

  @impl true
  def preflight(config), do: ...       # [{:error | :warning, message}], no network

  def render(html) do
    config = Datumo.Capability.config(__MODULE__)
    ...
  end
end
```

The spec (see `Datumo.Capability`) gives the installer, preflight, health, the
deploy recipe and the docs everything they need, so a capability writes no
installer code. The optional callbacks are `enabled?/1`, `preflight/1`,
`live?/1`, `status/1`, `checks/2`, `children/1`, `backup_paths/1` and
`instructions/1`.

Rules for a capability:

- **A test adapter**, and helpers to test the code that calls it. Every
  capability ships one.
- **Errors say whether to retry**: `{:error, :transient, reason}` (the
  automation's row waits and retries) or `{:error, :permanent, reason}` (it's
  parked).
- **Never log personal data** (addresses, bodies).
- **The contract** (`contract: 1`) is the module's API and config keys. A
  change apps must follow is a new contract, with an upgrade script; the old
  one stays accepted for two minors.

### Names

- Module: your own namespace (`Acme.Pdf`). `Datumo.*` is the Datumo team's.
- Hex: `datumo_<capability>` for a capability, `datumo_<capability>_<provider>`
  for an adapter package. The prefix is open to anyone.

### Its docs page

Generated parts come from the spec: config keys, variables, checks, status,
test helpers, contract. Write these by hand:

- setup and credentials;
- the provider's limits;
- which errors are transient and which permanent;
- **data that leaves the system**: which personal data goes to which vendor,
  and where the vendor keeps it.

### Packs that need one

A pack version names what it needs; an app on an older version isn't asked
for it:

```elixir
use Datumo.Pack,
  namespace: "datumo.auth",
  versions: [
    {1, Datumo.Auth.Model.V1},
    {2, Datumo.Auth.Model.V2,
     hooks: [...],
     requires: [{Datumo.Mail, contract: 1}],
     env: [TOKEN_SECRET: :generated_secret]}
  ]
```

`env:` lists the variables the pack needs on the server; the deploy recipe
writes them (as `<APP>_TOKEN_SECRET`).
