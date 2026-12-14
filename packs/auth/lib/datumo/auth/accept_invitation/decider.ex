defmodule Datumo.Auth.AcceptInvitation.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Auth.{AcceptInvitation, AccountEvents}
  alias Datumo.Auth.Events.{InvitationAccepted, RoleGranted}

  # The link's event names the account; then the account's own events.
  @impl true
  def query(%AcceptInvitation{fingerprint: f}),
    do: types(~w(datumo.auth.InvitationSent)) |> tags(["datumo.auth.link:#{f}"])

  @impl true
  def next_query(%{account_id: id}) when is_binary(id), do: AccountEvents.query(id)
  def next_query(_s), do: []

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(%AcceptInvitation{} = cmd, s) do
    invitation = s.invitation

    cond do
      s.status == "active" ->
        {:error, :already_accepted}

      s.status != "pending" or invitation == nil or invitation.fingerprint != cmd.fingerprint ->
        {:error, :invalid_link}

      not AccountEvents.before?(cmd.accepted_at, invitation.expires_at) ->
        {:error, :link_expired}

      true ->
        roles =
          for role <- invitation.roles,
              do: %RoleGranted{account_id: s.account_id, role: role, granted_at: cmd.accepted_at}

        {:ok,
         [
           %InvitationAccepted{
             account_id: s.account_id,
             invitation_id: invitation.id,
             password_hash: cmd.password_hash,
             context: invitation.context,
             accepted_at: cmd.accepted_at
           }
           | roles
         ]}
    end
  end
end
