defmodule Datumo.Auth.ResetPassword do
  @moduledoc """
  A new password with the token from a reset link: only the account's
  latest link, before it expires, once. Then every session of the account
  ends and a notice mail goes out. No sign-in: the person signs in next.
  API keys stay (another credential); the notice can list them.
  """
  use Datumo.Command,
    generated: [:fingerprint, :password_hash, :reset_at],
    optional: [:token, :fingerprint, :password_hash]

  alias Datumo.Auth.{AccountEvents, Password, Token}

  embedded_schema do
    field :token, :string, redact: true
    field :password, :string, redact: true
    field :fingerprint, :string
    field :password_hash, :string, redact: true
    field :reset_at, :string
  end

  def generated(_actor), do: %{reset_at: AccountEvents.now_precise()}

  def changeset(params, generated) do
    changeset =
      super(
        params,
        Map.put(generated, :fingerprint, Token.fingerprint(AccountEvents.param(params, :token)))
      )
      |> validate_required([:fingerprint], message: "isn't a link's")
      |> Datumo.Auth.RegisterAccount.check_password()

    if changeset.valid?,
      do: put_change(changeset, :password_hash, Password.hash(get_field(changeset, :password))),
      else: changeset
  end
end
