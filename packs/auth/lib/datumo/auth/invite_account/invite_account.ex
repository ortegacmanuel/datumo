defmodule Datumo.Auth.InviteAccount do
  @moduledoc """
  An account for an email, pending until the person accepts the invitation
  and chooses their password. Whoever the pack line's `invite:` names may
  invite (a role, `:signed_in`; `false`: nobody but the app itself).

  The server fills the ids, the instant, who invites, the link's
  fingerprint and its expiry (72 hours). `roles` are kept only when the
  inviter could grant them ("Grant role"); `context` is the app's own,
  non-personal data, handed back when the invitation is accepted.

  An email that has a pending invitation is invited again: the same
  account, a new link, the old one void. An email with an account is
  refused: `{:error, :account_exists}`.
  """
  use Datumo.Command,
    generated: [:account_id, :invitation_id, :fingerprint, :expires_at, :invited_by, :invited_at],
    optional: [:roles, :context, :locale]

  alias Datumo.Auth.{AccountEvents, Link}

  @hours 72

  embedded_schema do
    field :email, :string
    field :roles, {:array, :string}, default: []
    field :context, :map, default: %{}
    field :locale, :string
    field :account_id, :string
    field :invitation_id, :string
    field :fingerprint, :string
    field :expires_at, :string
    field :invited_by, :map
    field :invited_at, :string
  end

  def generated(actor) do
    now = AccountEvents.now()
    id = Ecto.UUID.generate()

    %{
      invitation_id: id,
      fingerprint: Link.fingerprint(id),
      invited_at: now,
      expires_at: AccountEvents.plus(now, @hours * 3600),
      invited_by: Datumo.Pack.audit(Datumo.Auth, actor),
      # Who may invite, and grant what: checked in the changeset.
      __actor__: actor
    }
  end

  def changeset(params, generated) do
    {actor, generated} = Map.pop(generated, :__actor__)
    email = params |> AccountEvents.param(:email) |> then(&(is_binary(&1) && String.trim(&1)))

    account_id =
      (is_binary(email) && Datumo.Auth.StartSession.account_of(email)) || Ecto.UUID.generate()

    changeset =
      super(params, Map.put(generated, :account_id, account_id))
      |> update_change(:email, &String.trim/1)
      |> validate_format(:email, ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/, message: "isn't an email")
      |> validate_length(:email, max: 254)
      |> validate_change(:roles, fn :roles, roles ->
        if Enum.all?(roles, &(&1 in Datumo.Auth.Roles.names())),
          do: [],
          else: [roles: "aren't all the app's roles"]
      end)

    cond do
      not changeset.valid? ->
        changeset

      not Datumo.Auth.allowed?(actor, Datumo.Pack.settings(Datumo.Auth).invite) ->
        add_error(changeset, :email, "may not be invited by this caller")

      # Roles only from someone who could grant them.
      not Datumo.Auth.may?(actor, "Grant role") ->
        put_change(changeset, :roles, [])

      true ->
        changeset
    end
  end
end
