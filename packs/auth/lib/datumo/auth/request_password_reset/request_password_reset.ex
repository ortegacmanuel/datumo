defmodule Datumo.Auth.RequestPasswordReset do
  @moduledoc """
  Someone asks for a link to reset the password of an email. The answer is
  the same whether an account has it or not: the mail goes out later, from
  "Send account email". The server finds the account (the vault's
  `lookup`), fills the request's id, its link's fingerprint, the instant
  and the expiry (one hour). Only the latest link works.

  Not sent, and recorded as declined (same answer): no active account has
  the email, or the account asked less than 5 minutes ago, or 5 times in
  the last hour.
  """
  use Datumo.Command,
    generated: [:account_id, :request_id, :fingerprint, :requested_at, :expires_at],
    optional: [:account_id, :locale]

  alias Datumo.Auth.{AccountEvents, Link}

  @hour 3600

  embedded_schema do
    field :email, :string
    field :locale, :string
    field :account_id, :string
    field :request_id, :string
    field :fingerprint, :string
    field :requested_at, :string
    field :expires_at, :string
  end

  def generated(_actor) do
    now = AccountEvents.now()
    id = Ecto.UUID.generate()

    %{
      request_id: id,
      fingerprint: Link.fingerprint(id),
      requested_at: now,
      expires_at: AccountEvents.plus(now, @hour)
    }
  end

  def changeset(params, generated) do
    email = AccountEvents.param(params, :email)

    account_id =
      if is_binary(email), do: Datumo.Auth.StartSession.account_of(String.trim(email))

    super(params, Map.put(generated, :account_id, account_id))
    |> validate_length(:email, max: 254)
  end
end
