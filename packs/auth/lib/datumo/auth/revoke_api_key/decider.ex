defmodule Datumo.Auth.RevokeApiKey.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Auth.Events.ApiKeyRevoked
  alias Datumo.Auth.RevokeApiKey

  @impl true
  def query(%RevokeApiKey{key_id: id}),
    do:
      types(~w(datumo.auth.ApiKeyIssued datumo.auth.ApiKeyRevoked))
      |> tags(["datumo.auth.key:#{id}"])

  @impl true
  def initial_state, do: nil

  @impl true
  def apply_event(_key, %{"event_type" => "datumo.auth.ApiKeyIssued", "event_data" => d}),
    do: %{account_id: d["account_id"], fingerprint: d["fingerprint"], revoked: false}

  def apply_event(%{} = key, %{"event_type" => "datumo.auth.ApiKeyRevoked"}),
    do: %{key | revoked: true}

  def apply_event(key, _record), do: key

  # Another account's key is as unknown as one that doesn't exist.
  @impl true
  def execute(%RevokeApiKey{account_id: me}, %{account_id: owner}) when owner != me,
    do: {:error, :unknown_key}

  def execute(_cmd, nil), do: {:error, :unknown_key}
  def execute(_cmd, %{revoked: true}), do: {:error, :already_revoked}

  def execute(%RevokeApiKey{} = cmd, key),
    do:
      {:ok,
       [
         %ApiKeyRevoked{
           key_id: cmd.key_id,
           account_id: key.account_id,
           fingerprint: key.fingerprint,
           revoked_at: cmd.revoked_at
         }
       ]}
end
