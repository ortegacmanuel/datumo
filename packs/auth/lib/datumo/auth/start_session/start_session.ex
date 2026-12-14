defmodule Datumo.Auth.StartSession do
  @moduledoc """
  Sign-in: an email, a password, and the token the caller will keep (the
  cookie's; `Datumo.Auth.Token.new/0`). The server finds the account by its
  email (the vault, `lookup`), so the decision reads only that account's
  events; the event keeps the token's fingerprint, never the token.

  Too many attempts for the email in a minute are refused by the shape
  (`Datumo.Auth.Throttle`). A wrong password and an unknown email are the
  same error, after the same work: `:invalid_credentials`.
  """
  use Datumo.Command,
    generated: [:account_id, :fingerprint, :started_at],
    optional: [:account_id, :password, :token]

  alias Datumo.Auth.{AccountEvents, Throttle, Token}

  embedded_schema do
    field :email, :string
    field :password, :string, redact: true
    field :token, :string, redact: true
    field :account_id, :string
    field :fingerprint, :string
    field :started_at, :string
  end

  def generated(_actor), do: %{started_at: AccountEvents.now_precise()}

  def changeset(params, generated) do
    email = AccountEvents.param(params, :email)

    generated =
      Map.merge(generated, %{
        fingerprint: Token.fingerprint(AccountEvents.param(params, :token)),
        account_id: if(is_binary(email), do: Datumo.Auth.StartSession.account_of(email))
      })

    changeset = super(params, generated)

    case changeset.valid? && Throttle.email(email) do
      {:error, seconds} ->
        add_error(changeset, :email, "too many attempts: try again in %{seconds} s",
          validation: :throttled,
          seconds: seconds
        )

      _ ->
        changeset
    end
  end

  @doc false
  # The account holding the email in the app's vault, or nil.
  def account_of(email) do
    case Datumo.Pack.app_model(Datumo.Auth) do
      nil ->
        nil

      model ->
        case model.lookup({:account_id, :email}, email) do
          {:ok, id} -> id
          :error -> nil
        end
    end
  end
end
