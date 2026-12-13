# datumo_erasure

The right to erasure (GDPR Art. 17) as a [Datumo](https://hex.pm/packages/datumo)
pack: requests, deferrals, extensions, refusals, the erasing, and the record
of it all. It works on Datumo's personal data layer (`Datumo.Store.Personal`):
the values an app's model declares `personal:` live in a vault, outside the
events, and erasing forgets them there.

## Bringing it in

```elixir
# mix.exs
{:datumo_erasure, "~> 0.1"}
```

```sh
mix datumo.pack.install Datumo.Erasure --set subject=member_id
```

That writes one line in `model.ex`, and the hooks module to write:

```elixir
pack Datumo.Erasure,
  version: 3,
  hooks: Library.Packs.Erasure,
  subject: :member_id,
  labels: [chapter: "Datos personales", "Request erasure": "Olvidar a la persona"],
  access: [
    "Request erasure": :member,
    "Personal data held": :member,
    "Erasure record": :member,
    "Record erasure request": :admin
  ]
```

`subject:` is the field naming the person in the app's personal fields
(their `subject:`). Give the layer a ledger, on a disk the backups don't
cover:

```elixir
personal: [
  vault: {Datumo.Vault.Files, path: "/opt/library/data/vault"},
  ledger: {Datumo.Ledger.Files, path: "/opt/library/ledger/erasures.jsonl"},
  secret: {:env, "LIBRARY_VAULT_SECRET"}
]
```

## The slices (model version 3)

| Slice | What |
|---|---|
| Request erasure | `RequestErasure(subject_id, purposes)`. For each purpose holding the person's data (all, when none is named): `ErasureRequested`, due in a month, for one erased on request; `ErasureDeferred` until its period ends, with its ground, for one the law makes the app keep. |
| Record erasure request | The same, for a request that came another way (email, letter, call): staff give the day it was received, not in the future, and the month runs from then. |
| Extend erasure deadline | `ErasureExtended`: up to three months from the request (Art. 12(3)). |
| Refuse erasure | `ErasureRefused` for a pending request, with its ground (Art. 17(3)). |
| Restrictions to apply | The deferrals not restricted yet. |
| Restrict | The automation: restricts a deferral's values (Art. 18), records `ErasureRestricted`. |
| Erasures to do | What's to erase on a day: requests, and deferrals whose date has come; late ones marked. |
| Erase | The automation: calls `notify_subject/1` (version 3), erases the values, calls `notify_recipients/1`, records `ErasureCompleted`. |
| Erasure record | A person's history: every outcome with its dates and grounds. |
| Personal data held | For one person, each purpose holding their data: what asking would do (erased within the month, or kept until a date on the app's ground) and where it stands. What a screen shows before and after the person asks. |

Version 2 is the same without "Record erasure request", "Personal data
held" and `notify_subject/1`; version 1 also without the two restriction
slices.

**The screen is the app's.** The pack has none: the app draws it in its
own layout and language, and calls the slices by name. Both views read
`nil` for anyone the app's `may_request?/2` doesn't let ask for the
person, so they can be served to people for their own. The screen can't
be the only way to ask: a request by email or letter counts from the day
it arrives ("Record erasure request").

**While deferred, restricted.** A deferred purpose's values are kept, but
read as forgotten everywhere except in the app's read models that declare
the purpose: `read_model Mod, reads_purposes: [:contracts]`. Declare it on
the views that must go on using the data for that purpose, and only those.

No event of the pack holds personal data. Their types start with
`datumo.erasure.`, their tag is `datumo.erasure.subject:<id>`.

**When a deferral ends.** The period of a `retain:` purpose runs from the
`from:` date field of the latest event holding the person's data for it,
or, without `from:`, from when that event was written (`"recorded_at"`,
which Datumo writes since 0.7.42). The person's id must be one of those
events' tags for the pack to read them; when it isn't, or an older event
doesn't say when it was written, the period runs from the request: never
sooner than the law asks. `mix datumo.check` names the events it can't
read.

## Responsibilities

What the pack does:

- records every request, deferral, extension, refusal and completion, with
  dates and grounds, and no personal data;
- decides deferrals from the purposes the app's model declares;
- restricts a deferred purpose's values until they're due (version 2);
- erases the values from the vault when due, and keeps erasing (and
  restricting) them after a restore, through the ledger, before the app
  serves;
- lists what's due and what's late.

What stays with the app:

- **who may ask**: `may_request?/2`, and the `access:` of each slice;
- **checking the requester is who they say** before the command is sent;
- **telling recipients**: `notify_recipients/1` (Art. 19);
- **data outside the vault**: files, exports, emails, other systems. An
  automation of the app can react to `datumo.erasure.ErasureCompleted`;
- **answering the person** within the deadline, with the outcome and its
  ground;
- **refusals**: deciding when an exception applies;
- **the ledger's disk**: outside the backups, never restored from an older
  copy;
- **which views may read restricted data**: `reads_purposes:`, only where
  the purpose needs it.

## Publishing

In the Datumo repo the package builds against the Datumo beside it. To
publish against the released Datumo: `DATUMO_HEX=1 mix hex.publish`.
