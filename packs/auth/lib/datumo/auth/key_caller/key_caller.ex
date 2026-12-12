defmodule Datumo.Auth.KeyCaller do
  @moduledoc """
  Whose key a request carries: asked with the token (`%{token: …}`) or its
  fingerprint. `%{key_id, account_id, valid}`, or `nil` when no key has it.
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  alias Datumo.Auth.Token

  @impl true
  def args(%{"token" => token}), do: %{token: token}
  def args(_params), do: nil

  @impl true
  def query(%{token: token}), do: query(%{fingerprint: Token.fingerprint(token) || "-"})

  def query(%{fingerprint: f}),
    do:
      types(~w(datumo.auth.ApiKeyIssued datumo.auth.ApiKeyRevoked))
      |> tags(["datumo.auth.token:#{f}"])

  @impl true
  def initial_state, do: nil

  @impl true
  def apply_event(_key, %{"event_type" => "datumo.auth.ApiKeyIssued", "event_data" => d}),
    do: %{key_id: d["key_id"], account_id: d["account_id"], valid: true}

  def apply_event(%{} = key, %{"event_type" => "datumo.auth.ApiKeyRevoked"}),
    do: %{key | valid: false}

  def apply_event(key, _record), do: key
end
