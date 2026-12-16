defmodule Datumo.Auth.InviteAccount.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Auth.{AccountEvents, InviteAccount}
  alias Datumo.Auth.Events.InvitationSent

  @impl true
  def query(%InviteAccount{account_id: id}), do: AccountEvents.query(id)

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(_cmd, %{status: "active"}), do: {:error, :account_exists}

  # Withdrawn, its email not forgotten yet (a moment): the address is
  # still held. Asked again in a moment, it's a new account.
  def execute(_cmd, %{status: "withdrawn", forgotten: false}),
    do: {:error, :invitation_being_withdrawn}

  # Pending for someone else (another context: a team, a company) and its
  # link still open: the invitation stays theirs. Invited again for the
  # same one, or once the link expired: a new link.
  def execute(%InviteAccount{} = cmd, %{status: "pending", invitation: %{} = held}) do
    if stored(cmd.context) == stored(held.context) or expired?(held.expires_at, cmd.invited_at),
      do: invite(cmd),
      else: {:error, :invited_elsewhere}
  end

  def execute(%InviteAccount{} = cmd, _s), do: invite(cmd)

  # As the event keeps it: string keys, nothing for an empty context.
  defp stored(context) when context in [nil, %{}], do: %{}
  defp stored(context), do: context |> Jason.encode!() |> Jason.decode!()

  defp expired?(expires_at, now) do
    with {:ok, expires, _} <- DateTime.from_iso8601(to_string(expires_at)),
         {:ok, at, _} <- DateTime.from_iso8601(to_string(now)) do
      DateTime.compare(at, expires) != :lt
    else
      _ -> false
    end
  end

  defp invite(%InviteAccount{} = cmd),
    do:
      {:ok,
       [
         %InvitationSent{
           account_id: cmd.account_id,
           invitation_id: cmd.invitation_id,
           email: cmd.email,
           fingerprint: cmd.fingerprint,
           roles: cmd.roles || [],
           context: cmd.context || %{},
           locale: cmd.locale,
           expires_at: cmd.expires_at,
           invited_by: cmd.invited_by,
           invited_at: cmd.invited_at
         }
       ]}
end
