defmodule Datumo.Auth.RevokeSessions do
  @moduledoc """
  Ends every session of an account opened until now, whatever its token.
  The account is the caller's own; the app itself (`:system`) names it,
  for an admin's screen or an automation (an erasure: `reason:
  "erasure"`).

  `reason`: `"sign_out_everywhere"` (the default), `"erasure"` or
  `"admin"`. With `token` (a new one, `Datumo.Auth.Token.new/0`), that
  device stays signed in on a new session: "Sign out everywhere"
  (`Datumo.Auth.Plug.sign_out_everywhere/1`).
  """
  use Datumo.Command,
    generated: [:fingerprint, :revoked_at],
    optional: [:token, :fingerprint, :reason]

  alias Datumo.Auth.{AccountEvents, Token}

  @reasons ~w(sign_out_everywhere erasure admin)

  embedded_schema do
    field :account_id, :string
    field :reason, :string, default: "sign_out_everywhere"
    field :token, :string, redact: true
    field :fingerprint, :string
    field :revoked_at, :string
  end

  def generated(actor),
    do: %{revoked_at: AccountEvents.now_precise(), __account__: own(actor)}

  # Anyone but the app itself revokes its own sessions only.
  defp own(:system), do: nil
  defp own(actor) when is_map(actor), do: actor[:account_id] || :nobody
  defp own(_actor), do: :nobody

  def changeset(params, generated) do
    {own, generated} = Map.pop(generated, :__account__)
    token = AccountEvents.param(params, :token)

    generated =
      generated
      |> Map.put(:fingerprint, Token.fingerprint(token))
      |> then(&if(own, do: Map.put(&1, :account_id, own), else: &1))

    super(params, generated)
    |> validate_inclusion(:reason, @reasons)
    |> validate_change(:account_id, fn :account_id, id ->
      if id == :nobody, do: [account_id: "isn't the caller's"], else: []
    end)
  end
end
