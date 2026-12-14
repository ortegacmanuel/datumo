defmodule Datumo.Auth.WithdrawInvitation.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Withdraw invitation"

  alias Datumo.Auth.Events.{InvitationAccepted, InvitationSent, InvitationWithdrawn}
  alias Datumo.Auth.WithdrawInvitation

  scenario "A pending invitation is withdrawn" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "f1",
        roles: ["admin"],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      }
    ]

    decide %WithdrawInvitation{account_id: "a1", withdrawn_at: "2026-12-14T11:00:00Z"}

    expect {:ok,
            [
              %InvitationWithdrawn{
                account_id: "a1",
                invitation_id: "i1",
                withdrawn_at: "2026-12-14T11:00:00Z"
              }
            ]}
  end

  scenario "An accepted one isn't an invitation any more" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "f1",
        roles: ["admin"],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      },
      %InvitationAccepted{
        account_id: "a1",
        invitation_id: "i1",
        password_hash: "$argon2id$x",
        context: %{},
        accepted_at: "2026-12-14T10:30:00Z"
      }
    ]

    decide %WithdrawInvitation{account_id: "a1", withdrawn_at: "2026-12-14T11:00:00Z"}

    expect {:error, :no_pending_invitation}
  end
end
