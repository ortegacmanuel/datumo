defmodule Datumo.Auth do
  @moduledoc """
  Accounts, sign-in, sessions, API keys and roles as a Datumo pack: every
  fact an event, every rule a decider with its scenarios. One line in the
  app's model:

      pack Datumo.Auth,
        version: 1,
        hooks: MyApp.Packs.Auth,
        roles: [:admin],
        labels: [chapter: "Cuentas y acceso", "Start session": "Iniciar sesión"],
        access: [
          "Register account": :admin,
          "Start session": :public,
          "Renew session": :public,
          "End session": :public,
          "Account": :signed_in,
          "Grant role": :admin
        ]

  The app declares the purpose `:account` in its `personal_purposes`: the
  email (unique) and the password's hash are personal, in the vault, so the
  app runs the personal data layer (`Datumo.Store.Personal`), and the
  erasure pack forgets them on request.

  ## Settings

    * `roles:` the app's roles, atoms (`[:admin]`); "Grant role" takes no other.
    * `min_password:` (15) and `max_password:` (64): a new password's length.
    * `session_days:` (30), `renew_after_days:` (7), `grace_seconds:` (120):
      a session's life (`Datumo.Auth.Session`).
    * `sign_in_per_minute:` (10) attempts per email, and
      `sign_in_per_ip_minute:` (60) per IP address (`Datumo.Auth.Throttle`).
    * `cookie:` (`"datumo_session"`): the session cookie's name (`Datumo.Auth.Plug`).
    * `session:` (`""`): with a key, the token lives in the Plug session under
      it instead of its own cookie, for Phoenix LiveView (`Datumo.Auth.Plug`).
    * `sign_up:` (`:open`): `:invite_only` refuses "Register account" to
      anyone not signed in (model version 2's invitations instead).
    * `invite:` (`:admin`): who may invite and withdraw invitations, a role,
      `:signed_in`, or `false` (only the app itself).

  ## Hooks the app writes

    * `may_register?(registered_by, email)`: whether this caller may
      register an account for this email (`registered_by` is the actor as
      the app's identity audits it). A no refuses the command, nothing written.
    * `weak_password?(password, email)`: whether a new password is too common
      for the app (its lists, its own words). `false` keeps only the length rule.

  Model version 2 also asks for:

    * `link(kind, token)`: the app's URL for a mail's link, `kind`
      `"invitation"` or `"password_reset"`
      (`"https://my.app/reset/" <> token`). The page only shows (GET); its
      button does the work (POST), so a mail scanner can't use the link up.
    * `email(kind, assigns)`: the mail, a `%Swoosh.Email{}` (subject and
      bodies; `to` and `from` are filled in), in the app's language and
      brand. `kind`: `"invitation"`, `"password_reset"`,
      `"password_changed"`, `"password_reset_done"`. `assigns`: `to`,
      `link`, `expires_at`, `locale`, `account_id`.

  ## Model version 2

  Invitations ("Invite account", "Accept invitation", "Withdraw
  invitation"), "Revoke sessions" (sign out everywhere), "Change password"
  (with the current password or a sign-in less than 20 minutes old),
  "Request password reset" and "Reset password", and the mails they owe,
  sent by "Send account email" through the `Datumo.Mail` capability (it
  requires its contract 1). Links are `Datumo.Auth.Link` tokens, signed with
  the server's `<APP>_TOKEN_SECRET` (the pack's `env:`; `mix
  datumo.deploy.setup` generates it). `invite_admin/2` invites the first
  admin. Version 1's events don't change.

  ## Model version 3

  Version 2, and "Pending invitations": the invitations not accepted or
  withdrawn yet, the most recent first (email, roles, when, until when),
  for the screen that invites to list them, invite again or withdraw. No
  new event.

  ## Who is calling

  `Datumo.Auth.Identity` turns a session token or an API key into an actor,
  `%{account_id:, roles:, key_id:}`, for the app's identity to use or wrap;
  `Datumo.Auth.Plug` reads the cookie on every request and renews it when
  it's due. A session ends for good when its account's sessions are
  revoked after it opened, and any session or key stops when its account
  is erased (its email reads as forgotten) or isn't active.
  """
  use Datumo.Pack,
    namespace: "datumo.auth",
    versions: [
      {1, Datumo.Auth.Model.V1},
      {2, Datumo.Auth.Model.V2,
       hooks: [may_register?: 2, weak_password?: 2, email: 2, link: 2],
       requires: [{Datumo.Mail, contract: 1}],
       env: [TOKEN_SECRET: :generated_secret]},
      {3, Datumo.Auth.Model.V3,
       hooks: [may_register?: 2, weak_password?: 2, email: 2, link: 2],
       requires: [{Datumo.Mail, contract: 1}],
       env: [TOKEN_SECRET: :generated_secret]}
    ],
    options: [
      roles: {:list, []},
      min_password: {:integer, 15},
      max_password: {:integer, 64},
      session_days: {:integer, 30},
      renew_after_days: {:integer, 7},
      grace_seconds: {:integer, 120},
      sign_in_per_minute: {:integer, 10},
      sign_in_per_ip_minute: {:integer, 60},
      cookie: {:string, "datumo_session"},
      session: {:string, ""},
      sign_up: {:atom, :open},
      invite: {:atom, :admin}
    ],
    hooks: [may_register?: 2, weak_password?: 2]

  @doc false
  # `mix datumo.check`: what the pack needs of the app's model.
  def problems(model, %Datumo.Pack.Use{settings: settings}) do
    roles = settings.roles

    purpose =
      if Enum.any?(model.purposes, &(&1.name == :account)),
        do: [],
        else: [
          "the app's `personal_purposes` must declare `purpose :account` (the account's email and password)"
        ]

    roles_problems =
      if is_list(roles) and Enum.all?(roles, &is_atom/1),
        do: [],
        else: ["`roles:` is a list of atoms, not #{inspect(roles)}"]

    sign_up =
      if settings.sign_up in [:open, :invite_only],
        do: [],
        else: ["`sign_up:` is :open or :invite_only, not #{inspect(settings.sign_up)}"]

    purpose ++ roles_problems ++ sign_up
  end

  @doc """
  The model version of the pack the app runs (its `pack` line), or `nil`
  when no app brought it in.
  """
  def version do
    Datumo.Pack.model(__MODULE__).packs
    |> Enum.find_value(&(&1.module == __MODULE__ && &1.version))
  rescue
    _ -> nil
  end

  @doc """
  Whether `actor` passes `access` as the app's identity answers it: the app
  itself (`:system`) always, `:public` anyone, `false` nobody else.
  """
  def allowed?(:system, _access), do: true
  def allowed?(_actor, :public), do: true
  def allowed?(_actor, false), do: false
  def allowed?(nil, _access), do: false

  def allowed?(actor, access) do
    with model when model != nil <- Datumo.Pack.app_model(__MODULE__),
         identity when identity != nil <- model.__datumo_identity__() do
      identity.allowed?(actor, access)
    else
      _ -> false
    end
  end

  @doc "Whether `actor` may call the pack's slice `name` (`\"Grant role\"`) by its access."
  def may?(:system, _name), do: true

  def may?(actor, name) do
    access =
      Datumo.Pack.model(__MODULE__)
      |> Datumo.Model.all_slices()
      |> Enum.find_value(fn {_, s} -> s.name == "datumo.auth/" <> name && s.access end)

    access != nil and allowed?(actor, access)
  end

  @doc """
  Invites the app's first admin by email (model version 2): "Invite
  account" as the app itself, with the role `:admin`. Refuses when an
  account already holds the role, unless `force: true`. Returns `{:ok,
  %{link:, mail:}}`: the invitation's link (for the operator's own
  terminal: it works before mail is set up), and whether mail is on (then
  "Send account email" mails it too). No password passes through a shell.

      bin/my_app rpc 'Datumo.Auth.invite_admin("you@example.com")'
      mix datumo.auth.invite_admin root@SERVER you@example.com

  Options: `force:`, `role:` (`:admin`), `locale:`, `model:` (the app's).
  """
  def invite_admin(email, opts \\ []) do
    model = Keyword.get(opts, :model) || Datumo.Pack.app_model(__MODULE__)
    role = opts |> Keyword.get(:role, :admin) |> to_string()

    cond do
      (version() || 1) < 2 ->
        {:error, :needs_model_version_2}

      role not in Datumo.Auth.Roles.names() ->
        {:error, {:not_a_role, role}}

      model.read("datumo.auth/Role holders", %{role: role}, :system) != [] and
          not Keyword.get(opts, :force, false) ->
        {:error, :admin_exists}

      true ->
        params = %{email: email, roles: [role], locale: opts[:locale]}

        with {:ok, [sent | _]} <- model.execute("datumo.auth/Invite account", params, :system) do
          link =
            Datumo.Pack.hook(__MODULE__, :link, [
              "invitation",
              Datumo.Auth.Link.token(sent.invitation_id)
            ])

          {:ok,
           %{link: link, mail: if(Datumo.Capability.enabled?(Datumo.Mail), do: :on, else: :off)}}
        end
    end
  end
end
