defmodule Datumo.Auth.AcceptInvitation do
  @moduledoc """
  The invited person, with the token from their link, chooses a password:
  the account is active and gets the invitation's roles. The server fills
  the link's fingerprint (only the token's holder can accept), the
  password's hash and the instant. The password follows the same rule as
  "Register account". They sign in next, like after any sign-up.
  """
  use Datumo.Command,
    generated: [:fingerprint, :password_hash, :accepted_at],
    optional: [:token, :fingerprint, :password_hash]

  alias Datumo.Auth.{AccountEvents, Password, Token}

  embedded_schema do
    field :token, :string, redact: true
    field :password, :string, redact: true
    field :fingerprint, :string
    field :password_hash, :string, redact: true
    field :accepted_at, :string
  end

  def generated(_actor), do: %{accepted_at: AccountEvents.now()}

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
