defmodule Datumo.Auth.Roles do
  @moduledoc false
  # What the roles' commands share: the app's roles (`roles:` on its pack
  # line), and the account by id or, when only the email is given, by the
  # vault's lookup.

  import Ecto.Changeset

  def names, do: Enum.map(Datumo.Pack.settings(Datumo.Auth).roles, &to_string/1)

  def changeset(changeset, params) do
    email = Datumo.Auth.AccountEvents.param(params, :email)

    changeset =
      if get_field(changeset, :account_id) in [nil, ""] and is_binary(email),
        do: put_change(changeset, :account_id, Datumo.Auth.StartSession.account_of(email)),
        else: changeset

    changeset
    |> validate_required([:account_id], message: "no account has it")
    |> validate_inclusion(:role, names(), message: "isn't one of the app's roles")
  end
end
