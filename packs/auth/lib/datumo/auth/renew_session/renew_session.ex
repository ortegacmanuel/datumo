defmodule Datumo.Auth.RenewSession do
  @moduledoc """
  A session's token, replaced by a new one once it's due (`Datumo.Auth.Session`):
  the caller sends the token it has and the one it will keep. Only the
  fingerprints reach the event; without the old token, nothing is renewed,
  even knowing its fingerprint.
  """
  use Datumo.Command,
    generated: [:previous_fingerprint, :fingerprint, :renewed_at, :rule],
    optional: [:previous_token, :token]

  alias Datumo.Auth.{AccountEvents, Session, Token}

  embedded_schema do
    field :previous_token, :string, redact: true
    field :token, :string, redact: true
    field :previous_fingerprint, :string
    field :fingerprint, :string
    field :renewed_at, :string
    field :rule, :map
  end

  def generated(_actor), do: %{renewed_at: AccountEvents.now_precise(), rule: Session.rule()}

  def changeset(params, generated) do
    super(
      params,
      Map.merge(generated, %{
        previous_fingerprint: Token.fingerprint(AccountEvents.param(params, :previous_token)),
        fingerprint: Token.fingerprint(AccountEvents.param(params, :token))
      })
    )
  end
end
