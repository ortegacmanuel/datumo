# People and sign-in

Who uses an app, what each of them starts from, and how they sign in, the
Datumo way ([the doctrine](the-datumo-way.md#whos-calling-an-account-from-the-first-day)).
An app gets there in three steps, each one when it's ready for it:

1. **Who may call what**: the model's `access` and `actors`. Datumo alone.
2. **Pages, before sign-in**: datumo_live, with fake accounts in development.
3. **Sign-in**: datumo_auth, real accounts. Nothing from steps 1 and 2
   changes.

A new app can start at any of them: `mix datumo.new shop` has pages
(step 2), and `mix datumo.new shop --auth admin,member` has sign-in from
the first command (step 3, with invitations and password resets).

The examples are [Courses](building-courses.md): students enroll, an
administrator opens courses, anyone sees the catalogue.

## The actor is an account

Whoever calls the model, a page, the HTTP API, MCP, is an **actor**, and
the app's identity (`<App>.Identity`, written by `mix datumo.new`) says what
it may call. An actor is an account:

```elixir
%{account_id: "ana", roles: ["student"]}
```

It may call the slices whose `access` is one of its roles, the
`:signed_in` ones, and the `:public` ones, which anyone may, nobody
included. `:system` is the app's own code (automations); no request is it.

That shape is datumo_auth's. A fake account in development and a real one
signed in are the same map, so whatever reads the actor is written once:

```elixir
# a command: who is enrolling is who is calling
def generated(%{account_id: student}), do: %{student_id: student}

# a view: a student's own courses
def scope(%{account_id: student}), do: %{student_id: student}
```

## 1. Who may call what

A slice says who it's for when it's generated (`--access student`): on
the board, the lane it sits in. That name is what every transport checks,
against the account the app's identity knows. The model can say who
those names are:

    mix datumo.gen.actor admin "Administrator"
    mix datumo.gen.actor student
    mix datumo.gen.actor public "Visitor"

```elixir
actors do
  actor :admin, "Administrator"
  actor :student
  actor :public, "Visitor"
end
```

Without words, the name is made readable (`:student` is "Student"). The
order matters: someone who is several actors starts from the first
declared (below, **Where each actor starts**). In Courses every account
is a student, so the administrator comes first. Declaring an actor grants
nothing: the identity says which ones an account is.

Once a model declares actors, the `:actors` rule (`mix test`) holds every
slice's `access` is one of them and every actor is some slice's access.

### People in the story

Event Modeling draws a lane per user as well as per role: `Bo (Student)`,
the person's name and their role (Adam Dymitruk's users). Since 0.7.105 an
actor names its people and a step says who is at it with `by`:

```elixir
actor :student, "Student", people: ["Ana", "Bo", "Cy", "Dee"]

state_change "Enroll student" do
  ...
  by "Ana"
  access :student
end

repeats "Enroll student", as: "Bo enrolls", by: "Bo"
repeats "Course catalogue", as: "Both see it", by: ["Bo", "Dee"]
```

The IDE draws a lane per person, each after its role, and a step in each
of its people's lanes; a step with no `by` stays in its role's lane. On an
automation, `by` names the person it serves; its processor is drawn in
their lane, else in "System (Automation)". It's the story's notation only:
access, the transports and who signs in don't change.

The model refuses a `by` no actor's `people:` names, and one on a step
nobody may use (no `access`) or another role's (a person of `:member` at a
`:librarian` step); an open step (`:public`, `:signed_in`) or an
automation takes anyone. The `:people` rule warns about a person no step
is `by`. `mix datumo.gen.actor student "Student" --person Ana --person Bo`
declares them (declared again without `--person`, they stay);
`--by "Bo"` (repeatable) on `gen.state_change`, `gen.state_view`,
`gen.automation` and `gen.repeat` writes the step's.

**Where each actor starts.** Each actor starts somewhere: the views it
reads and the state changes it may start without choosing anything
first. It's derived, not declared: the views that need nothing to read
and the state changes that aren't about one thing, the actor's own first,
then `:signed_in`'s, then `:public`'s. `Model.menu(actor)` answers it, the
same for a page, the API or an agent. Someone with several roles is the
first actor declared that matches, with the others a link away. A home
page may show fewer of them (`config :courses, Datumo.Live.Home, homes:
[...]`, in `datumo_live`), never others. A [build
kit](https://github.com/ortegacmanuel/eventmodelers-elixir-fact-kit) writes
the actors from the board's lanes (`gen-actors.cjs`).

## 2. Pages, before sign-in

    # mix.exs
    {:datumo_live, "~> 0.1"}

    mix datumo.live.install --pages

Besides the pages and their design system, that writes who is calling, as
the app's own files:

| file | what it does |
|---|---|
| `<App>Web.Actor` | the actor of a page (`on_mount`): in development, the fake account chosen; elsewhere nobody |
| `<App>Web.DevSessionController` | `/dev/as/<name>`, in development only: act as one of the fake accounts, or `nobody` |
| `<App>Web.AccountBar` | the bar at the top (in the root layout): who you are, the others a click away |

The fake accounts are one per access the model names
(`Datumo.Live.Dev`): `student` is `%{account_id: "student", roles:
["student"]}`. A new slice's access is a click away without touching any
config. To try particular people, someone with two roles say, list them:

```elixir
# config/dev.exs
config :courses, CoursesWeb.DevSessionController,
  actors: %{
    "ana" => %{account_id: "ana", roles: ["student"]},
    "dee" => %{account_id: "dee", roles: ["student", "admin"]}
  }
```

`/` is the home of the actor you're acting as; nobody gets the public
landing. Outside development nobody is anyone: until people sign in, a
deployed app serves only its `:public` slices (and the HTTP API to whoever
holds the API token).

### What a row leads to

A view's rows offer the state changes of its chapter that the actor may
call and whose command takes ids the row has (every one of them): a course
row offers "Enroll student". Whom the role can never let call something
never sees it.

What may be done *now* depends on state, which `access` doesn't know: a
full course can't be enrolled in. The view says it, in a field holding
the slice the row leads to:

    mix datumo.gen.shape "Course catalogue" --returns list \
      --fields "course_id:string title:string capacity:integer seated:integer next_step:string" \
      --next-step next_step

```elixir
# the read model's project/2
step = if course.seated < course.capacity, do: "Enroll student", else: "Join waitlist"
Map.put(course, :next_step, step)
```

Its scenarios show it (each value is checked to be a slice of the model),
and the slices they name are the view's next steps: each is offered only
on the rows that lead to it; the other actions stay on every row. A view
with a next step also reaches across chapters: the catalogue offers "Join
waitlist", from the Waitlist chapter. The
decider still has the last word: two people may both see the last seat.

## 3. Sign-in

When people need to sign in, three commands:

    # mix.exs
    {:datumo_auth, "~> 0.1"}

    mix datumo.pack.install Datumo.Auth --version 1 --set roles=admin,student
    mix datumo.live.install --auth

**`pack.install`** brings datumo_auth into the model: accounts, sessions,
API keys and roles, as slices with their scenarios (`mix test` runs them
with the app's).

- The `pack` line in `model.ex`, with `roles:`, the roles an account may
  be granted: the actors that are roles.
- The `:account` purpose: an account's email and password hash are
  personal data, kept out of the events in a vault, erased on request
  (`erase: :on_request`, yours to change).
- The vault: in `config/dev.exs` (a file beside the store) and
  `config/test.exs` (in memory), each with its own secret, and `personal:`
  on `Datumo.App`.
- `lib/<app>/packs/auth.ex`, two hooks to write: who may register an
  account (`may_register?/2`; `%{"system" => true}` is the app's own code)
  and which passwords are too common (`weak_password?/2`).
  `mix datumo.check` names them until they're written.

**`live.install --auth`** makes the pages sign people in:

- `Actor`, `DevSessionController` and `AccountBar` become their signed-in
  versions. Each is replaced while it's still as step 2 wrote it; one
  you've changed is kept, and the task says so.
- The sign-in page (`SessionController`, `SessionHTML`), `/sign-in` and
  `/sign-out`, and `Datumo.Auth.Plug` in the `:browser` pipeline.
- In `config/dev.exs`, a development account per role (`admin@example.test`
  with a random password). They're real accounts of the model: chosen in
  the bar, one is registered and given its roles the first time, then
  signed in like anyone. Add more there; an account may have several roles.

What doesn't change: the model's slices, their scenarios, the identity
(`<App>.Identity` already finds datumo_auth's sessions and API keys) and
every leaf that reads the actor. The events written by fake accounts keep
their ids (`"student"`); a development store started over has none.

A test signs in the way a person does:

```elixir
defp signed_in(roles) do
  email = "#{System.unique_integer([:positive])}@example.test"
  password = "a password long enough #{System.unique_integer([:positive])}"
  auth = &Courses.Model.execute("datumo.auth/" <> &1, &2, :system)

  {:ok, _} = auth.("Register account", %{email: email, password: password})
  for role <- roles, do: {:ok, _} = auth.("Grant role", %{email: email, role: to_string(role)})

  conn = post(build_conn(), "/sign-in", session: %{email: email, password: password})
  recycle(conn)
end
```

### Signing up

Anyone may create an account when the pack line lets them: "Register
account" is `:public` in its `access:` (and `sign_up:` isn't
`:invite_only`), with `may_register?/2` saying yes. `live.install --auth`
then writes `/sign-up` (the account is made, then signed in) and links to
it from the sign-in page. Courses serves it when the pack comes in:

    mix datumo.pack.install Datumo.Auth --version 1 --set roles=admin,student \
      --access "Register account=public"

A new account has no role. What it may do is the app's rule, in its
identity: in Courses, every account is a student, with nothing to grant
(`:admin` is still a role an administrator grants):

```elixir
@impl true
def allowed?(%{account_id: id}, :student) when is_binary(id), do: true
def allowed?(actor, access), do: Datumo.Auth.Identity.allowed?(actor, access)
```

The menu asks the same `allowed?/2`, so a new account finds the student's
home. An app where a role must be granted first leaves the identity as
it is: the account signs in to the `:signed_in` slices until an
administrator grants one.

### Invitations and password resets

`--version 2` on the pack line adds invitations, password resets, changing
a password, signing out everywhere, and the account mails:

    # mix.exs
    {:datumo_mail, "~> 0.1"}

    mix datumo.capability.install Datumo.Mail
    mix datumo.pack.install Datumo.Auth --version 2 --set roles=admin,student
    mix datumo.live.install --auth

Serve the slices people reach without signing in, on the pack line:

```elixir
access: [
  "Accept invitation": :public,
  "Request password reset": :public,
  "Reset password": :public,
  "Change password": :signed_in,
  "Revoke sessions": :signed_in,
  "Invite account": :admin
]
```

`live.install --auth` writes their pages (`AccountController`): an
invitation's (`/invitation/:token`, the invited person sets a password),
a forgotten password's (`/forgot-password`, which answers the same whether
or not the email has an account, then `/reset/:token`) and `/account` (a
new password, signing out on every other device). A mail's link only shows
a page; its button does the work, so a mail scanner opening the link
doesn't use it up. Two more hooks:

```elixir
def link(kind, token), do: CoursesWeb.AccountController.link(kind, token)

def email("password_reset", assigns),
  do: Swoosh.Email.new(subject: "Set a new password", text_body: "#{assigns.link}")
# … "invitation", "password_changed", "password_reset_done"
```

A test catches the mail and follows its link (`Datumo.Mail.Test`):

```elixir
{_, [mail]} = Datumo.Mail.Test.run(send_account_email, {Datumo.Store.Personal, Courses.Model})
token = Datumo.Mail.Test.token(mail, "/reset/")
post(build_conn(), ~p"/reset/#{token}", account: %{password: "a new long passphrase"})
```

Version 1 sends no mail and needs no mail package.

### In production

`mix datumo.gen.deploy` writes the vault's production config, and `mix
datumo.deploy.setup` puts its secret (`<APP>_VAULT_SECRET`) in the
server's `.env`. The first administrator, with no password in any shell:

    mix datumo.auth.invite_admin root@SERVER you@example.com

(model version 2), or an account registered by the app's own code and
granted the role.

## An app from before 0.7.63

`mix datumo.new` wrote an identity whose actor was `%{user: name}`. Moving
it to accounts is a one-time change: the identity's `allowed?/2` and
`audit/1` on `%{account_id:, roles:}` (a new app's
`<App>.Identity` is the model), and each leaf the check names that reads
`%{user: …}`. datumo_live's earlier `Actor` (`dev_actor:` in the config) is
the app's own: `mix datumo.live.install --auth` keeps it and says what to
change; delete it first to have it written.
