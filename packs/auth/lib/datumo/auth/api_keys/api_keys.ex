defmodule Datumo.Auth.ApiKeys do
  @moduledoc """
  The caller's keys, newest first: id, name, when issued, and when revoked
  (`nil` while it works). Never a token: the screen showed it once.
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  @impl true
  def args(_params), do: %{}

  @impl true
  def scope(:system), do: %{}
  def scope(actor) when is_map(actor), do: %{account_id: actor[:account_id]}
  def scope(_actor), do: %{account_id: nil}

  @impl true
  def query(%{account_id: id}) when is_binary(id),
    do:
      types(~w(datumo.auth.ApiKeyIssued datumo.auth.ApiKeyRevoked))
      |> tags(["datumo.auth.account:#{id}"])

  def query(_args), do: :none

  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(keys, %{"event_type" => "datumo.auth.ApiKeyIssued", "event_data" => d}),
    do: [
      %{key_id: d["key_id"], name: d["name"], issued_at: d["issued_at"], revoked_at: nil}
      | keys
    ]

  def apply_event(keys, %{"event_type" => "datumo.auth.ApiKeyRevoked", "event_data" => d}),
    do:
      Enum.map(keys, fn k ->
        if k.key_id == d["key_id"], do: %{k | revoked_at: d["revoked_at"]}, else: k
      end)

  def apply_event(keys, _record), do: keys
end
