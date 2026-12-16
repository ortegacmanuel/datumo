defmodule Datumo.Auth.AccountLink do
  @moduledoc """
  What a link from an account mail is worth now, asked with its kind
  (`"reset"` or `"invitation"`) and its token (or the token's fingerprint),
  without spending it: the screen asks when the link is opened, so it shows
  the form only for a link that works, and a scanner that opens the link
  spends nothing.

  `%{kind:, state:, expires_at:}`, or `nil` when no link has that token.
  `state` is `"open"` (the form works until `expires_at`, which the screen
  compares), `"void"` (used, replaced by a newer link, voided by a changed
  password, or a withdrawn invitation) or, for an invitation, `"accepted"`.
  It folds the account as "Reset password" and "Accept invitation" decide,
  so the page and the submit don't disagree.
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  alias Datumo.Auth.{AccountEvents, Token}

  @kinds %{
    "reset" => "datumo.auth.PasswordResetRequested",
    "invitation" => "datumo.auth.InvitationSent"
  }

  @impl true
  def args(%{"kind" => kind, "token" => token}) when is_map_key(@kinds, kind),
    do: %{kind: kind, token: token}

  def args(_params), do: nil

  @impl true
  def query(%{kind: kind} = args) when is_map_key(@kinds, kind),
    do: types([@kinds[kind]]) |> tags(["datumo.auth.link:#{fingerprint(args)}"])

  def query(_args), do: :none

  @impl true
  def next_query(%{account_id: id}) when is_binary(id), do: AccountEvents.query(id)
  def next_query(_s), do: []

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def project(%{account_id: nil}, _args), do: nil

  def project(s, %{kind: "reset"} = args) do
    f = fingerprint(args)

    case s do
      %{status: "active", reset: %{fingerprint: ^f, expires_at: at}} -> link("reset", "open", at)
      _ -> link("reset", "void", nil)
    end
  end

  def project(s, %{kind: "invitation"} = args) do
    f = fingerprint(args)

    case s do
      %{status: "active"} ->
        link("invitation", "accepted", nil)

      %{status: "pending", invitation: %{fingerprint: ^f, expires_at: at}} ->
        link("invitation", "open", at)

      _ ->
        link("invitation", "void", nil)
    end
  end

  def project(_s, _args), do: nil

  defp link(kind, state, expires_at), do: %{kind: kind, state: state, expires_at: expires_at}

  defp fingerprint(%{fingerprint: f}) when is_binary(f), do: f
  defp fingerprint(%{token: t}), do: Token.fingerprint(t) || "-"
  defp fingerprint(_args), do: "-"
end
