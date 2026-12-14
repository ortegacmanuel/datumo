# datumo_mail

Sending e-mail as a [Datumo](https://hex.pm/packages/datumo) capability:
what an automation uses to send a mail the model says is owed. It sits on
[Swoosh](https://hex.pm/packages/swoosh)'s adapters (Lettermint, Resend,
Scaleway, Postmark, Brevo…), over HTTPS.

Deciding to send is the model's; sending is this. An event says a mail is
owed, a to-do view lists what's owed, and an automation's `work/1` builds
the mail and calls `Datumo.Mail.deliver/2`. Nothing about mail goes in
`model.ex`: Datumo sees the call.

## Installing

```elixir
# mix.exs
{:datumo_mail, "~> 0.1"}
```

```sh
mix deps.get
mix datumo.capability.install Datumo.Mail
```

That writes the config for dev (Swoosh's local mailbox), test (Swoosh's
Test adapter) and prod (`config/runtime.exs`, from the server's `.env`):

```elixir
config :my_app, Datumo.Mail,
  adapter: {:env, "MAIL_ADAPTER"},     # lettermint | resend | scaleway | … | none
  api_key: {:env, "MAIL_API_KEY"},
  from: {:env, "MAIL_FROM"},           # "MyApp <hello@notify.example.com>"
  reply_to: {:env, "MAIL_REPLY_TO"},
  daily_cap: 200
```

Send from a subdomain only for this app's mail (`notify.example.com`), so its
reputation is its own.

## Sending

```elixir
def work(row) do
  email =
    Swoosh.Email.new(to: row.email, subject: "Your reminder", text_body: "...")

  case Datumo.Mail.deliver(email, idempotency_key: "reminder/#{row.id}") do
    {:ok, provider_id} -> MarkReminderSent.new(%{id: row.id, provider_id: provider_id})
    {:error, :permanent, reason} -> GiveUpReminder.new(%{id: row.id, reason: inspect(reason)})
    {:error, :transient, reason} -> {:error, reason}
  end
end
```

A transient error (the provider down, throttling, mail off in a drill, the
daily cap) leaves the row to retry. A permanent one (a refused address) is
a fact to record.

## Testing

```elixir
{results, [email]} = Datumo.Mail.Test.run(automation, store)
assert email.to == [{"", "ana@example.com"}]
token = Datumo.Mail.Test.token(email, "/reset/")
```

`Swoosh.Adapters.Test.fail_next_delivery/2` makes the next sends fail.

## On the server

Preflight refuses to start with a provider and no key. To check DNS, TLS
from this release, and a test send:

```sh
bin/my_app eval 'Datumo.Capability.check(MyApp.Model, send_to: "me@example.com")'
```

## Data that leaves the system

The recipient's address, the subject and the body go to the provider, which
keeps them in its logs for as long as its plan says. Lettermint keeps them
in the EU.
