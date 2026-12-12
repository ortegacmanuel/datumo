defmodule Datumo.Auth.SessionView do
  @moduledoc """
  A session, by its token (`%{token: …}`, what the plug asks on every
  request) or its fingerprint: `%{account_id, valid, opened_at, renewable}`
  now (`now:` in the args to ask about another instant). `account_id` only
  while it's valid.
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  alias Datumo.Auth.{Session, Token}

  @impl true
  def args(%{"token" => token}), do: %{token: token}
  def args(_params), do: nil

  @impl true
  def query(%{token: token}), do: query(%{fingerprint: Token.fingerprint(token) || "-"})

  def query(%{fingerprint: f}),
    do: types(Session.types()) |> tags(["datumo.auth.session:#{f}"])

  @impl true
  def initial_state, do: Session.initial()

  @impl true
  def apply_event(s, record), do: Session.fold(s, record)

  @impl true
  def project(s, %{token: token} = args),
    do:
      project(
        s,
        args |> Map.delete(:token) |> Map.put(:fingerprint, Token.fingerprint(token) || "-")
      )

  def project(s, %{fingerprint: f} = args) do
    now = Map.get(args, :now) || DateTime.utc_now()
    Session.view(Session.get(s, f), now, Map.get(args, :rule) || Session.rule())
  end
end
