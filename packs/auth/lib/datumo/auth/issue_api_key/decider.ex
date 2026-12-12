defmodule Datumo.Auth.IssueApiKey.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Auth.Events.ApiKeyIssued
  alias Datumo.Auth.IssueApiKey

  @impl true
  def query(%IssueApiKey{fingerprint: f}),
    do: types(["datumo.auth.ApiKeyIssued"]) |> tags(["datumo.auth.token:#{f || "-"}"])

  @impl true
  def initial_state, do: :new

  @impl true
  def apply_event(_state, _record), do: :repeated

  @impl true
  def execute(%IssueApiKey{issued_with_key: key}, _state) when is_binary(key),
    do: {:error, :key_cannot_issue_keys}

  def execute(%IssueApiKey{name: name}, _state) when name in [nil, ""],
    do: {:error, :name_required}

  def execute(%IssueApiKey{fingerprint: nil}, _state), do: {:error, :token_required}
  def execute(_cmd, :repeated), do: {:error, :token_repeated}

  def execute(%IssueApiKey{} = cmd, :new),
    do:
      {:ok,
       [
         %ApiKeyIssued{
           key_id: cmd.key_id,
           account_id: cmd.account_id,
           name: String.trim(cmd.name),
           fingerprint: cmd.fingerprint,
           issued_at: cmd.issued_at
         }
       ]}
end
