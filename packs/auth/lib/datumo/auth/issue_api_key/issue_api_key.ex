defmodule Datumo.Auth.IssueApiKey do
  @moduledoc """
  A key for one of the caller's programs: it acts as the caller's account.
  The screen makes the token (`Datumo.Auth.Token.new/0`) and shows it once;
  the event keeps its fingerprint. The account, and whether the caller is
  itself a key, come from the actor: a key never issues keys, so a leaked
  one can't leave others behind that outlive its revocation.
  """
  use Datumo.Command,
    generated: [:key_id, :account_id, :fingerprint, :issued_at, :issued_with_key],
    optional: [:token, :fingerprint, :issued_with_key, :name]

  alias Datumo.Auth.{AccountEvents, Token}

  embedded_schema do
    field :key_id, :string
    field :account_id, :string
    field :name, :string
    field :token, :string, redact: true
    field :fingerprint, :string
    field :issued_at, :string
    field :issued_with_key, :string
  end

  def generated(actor),
    do: %{
      key_id: Ecto.UUID.generate(),
      account_id: actor[:account_id],
      issued_at: AccountEvents.now(),
      issued_with_key: actor[:key_id]
    }

  def changeset(params, generated),
    do:
      super(
        params,
        Map.put(generated, :fingerprint, Token.fingerprint(AccountEvents.param(params, :token)))
      )
end
