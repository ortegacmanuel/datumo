defmodule Datumo.Auth.StartSession.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Auth.{AccountEvents, Password, StartSession}
  alias Datumo.Auth.Events.{PasswordRehashed, SessionStarted}

  @impl true
  def query(%StartSession{account_id: id}), do: AccountEvents.query(id)

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(%StartSession{} = cmd, %{account_id: id} = account) do
    # A pending (invited) or withdrawn account has no password to match.
    result =
      if is_binary(id) and id == cmd.account_id and account.status == "active",
        do: Password.verify(cmd.password, account.password_hash),
        else: Password.verify(cmd.password, nil)

    case result do
      :error ->
        {:error, :invalid_credentials}

      {:ok, fresh} ->
        started = %SessionStarted{
          account_id: id,
          fingerprint: cmd.fingerprint,
          started_at: cmd.started_at
        }

        # An imported bcrypt hash becomes Argon2id: only now is the password at hand.
        rehashed =
          if fresh == :rehash,
            do: [
              %PasswordRehashed{
                account_id: id,
                password_hash: Password.hash(cmd.password),
                rehashed_at: cmd.started_at
              }
            ],
            else: []

        {:ok, [started | rehashed]}
    end
  end
end
