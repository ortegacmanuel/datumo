defmodule Datumo.Auth.ImportAccount do
  @moduledoc """
  An account the app kept before it used this pack, brought with its id,
  email, the hash of its password (Argon2id, or bcrypt: rehashed on its next
  sign-in) and when it was registered there. `imported_from` names the
  source (`"namu.UsuarioRegistrado"`). For a migration: the app serves it to
  `:system` or its admins only.
  """
  use Datumo.Command

  embedded_schema do
    field :account_id, :string
    field :email, :string
    field :password_hash, :string, redact: true
    field :registered_at, :string
    field :imported_from, :string
  end

  def changeset(params, generated) do
    super(params, generated)
    |> update_change(:email, &String.trim/1)
    |> validate_format(:email, ~r/^[^\s@]+@[^\s@]+$/, message: "isn't an email")
    |> validate_change(:password_hash, fn :password_hash, hash ->
      if Datumo.Auth.Password.known?(hash),
        do: [],
        else: [password_hash: "isn't an Argon2id or bcrypt hash"]
    end)
  end
end
