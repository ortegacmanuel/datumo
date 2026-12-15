defmodule Datumo.Auth.ChangePassword.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Auth.{AccountEvents, ChangePassword, Password, Session}
  alias Datumo.Auth.Events.{PasswordChanged, SessionStarted, SessionsRevoked}

  # The account's events, and the session the caller is on.
  @impl true
  def query(%ChangePassword{account_id: id, session_fingerprint: f}) do
    account = AccountEvents.query(id)

    if f,
      do: [account, types(Session.types()) |> tags(["datumo.auth.session:#{f}"])],
      else: account
  end

  @impl true
  def initial_state, do: %{account: AccountEvents.initial(), sessions: Session.initial()}

  @impl true
  def apply_event(s, %{"event_type" => t} = record) do
    s = if t in Session.types(), do: %{s | sessions: Session.fold(s.sessions, record)}, else: s

    if t in AccountEvents.types(),
      do: %{s | account: AccountEvents.fold(s.account, record)},
      else: s
  end

  @impl true
  def execute(%ChangePassword{} = cmd, %{account: account} = s) do
    cond do
      account.status != "active" ->
        {:error, :unknown_account}

      # A current password that's given must be right, fresh session or not:
      # a form that asks for it and takes a wrong one reads as broken.
      given?(cmd.current_password) and not right?(cmd.current_password, account) ->
        {:error, :wrong_password}

      not sudo?(cmd, s) ->
        {:error, :reauthenticate}

      true ->
        changed = %PasswordChanged{
          account_id: account.account_id,
          request_id: cmd.request_id,
          password_hash: cmd.password_hash,
          locale: cmd.locale,
          changed_at: cmd.changed_at
        }

        revoked = %SessionsRevoked{
          account_id: account.account_id,
          before: cmd.changed_at,
          reason: "password_changed"
        }

        kept =
          if cmd.fingerprint,
            do: [
              %SessionStarted{
                account_id: account.account_id,
                fingerprint: cmd.fingerprint,
                started_at: cmd.changed_at
              }
            ],
            else: []

        {:ok, [changed, revoked | kept]}
    end
  end

  # The current password, or a session of this account opened by signing in
  # less than 20 minutes ago and not revoked since.
  defp sudo?(cmd, %{account: account, sessions: sessions}) do
    password? = given?(cmd.current_password) and right?(cmd.current_password, account)

    session = cmd.session_fingerprint && Session.get(sessions, cmd.session_fingerprint)

    fresh? =
      session != nil and session.account_id == account.account_id and
        Session.fresh?(session, cmd.changed_at, cmd.rule) and
        (account.revoked_before == nil or
           not AccountEvents.before?(session.opened_at, account.revoked_before))

    password? or fresh?
  end

  defp given?(password), do: is_binary(password) and password != ""

  defp right?(password, account),
    do: match?({:ok, _}, Password.verify(password, account.password_hash))
end
