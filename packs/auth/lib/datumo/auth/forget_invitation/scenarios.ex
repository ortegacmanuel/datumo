defmodule Datumo.Auth.ForgetInvitation.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Forget withdrawn invitation"

  alias Datumo.Auth.Events.{InvitationForgotten, InvitationSent, InvitationWithdrawn}
  alias Datumo.Auth.ForgetInvitation

  scenario "A withdrawn invitation's email, forgotten" do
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
      %InvitationWithdrawn{
        account_id: "a1",
        invitation_id: "i1",
        withdrawn_at: "2026-12-14T11:00:00Z"
      }
    ]

    decide %ForgetInvitation{
      account_id: "a1",
      invitation_id: "i1",
      forgotten_at: "2026-12-14T11:00:01Z"
    }

    expect {:ok, [%InvitationForgotten{account_id: "a1", invitation_id: "i1"}]}
  end

  scenario "Forgotten once" do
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
      %InvitationWithdrawn{
        account_id: "a1",
        invitation_id: "i1",
        withdrawn_at: "2026-12-14T11:00:00Z"
      },
      %InvitationForgotten{
        account_id: "a1",
        invitation_id: "i1",
        forgotten_at: "2026-12-14T11:00:01Z"
      }
    ]

    decide %ForgetInvitation{
      account_id: "a1",
      invitation_id: "i1",
      forgotten_at: "2026-12-14T11:00:02Z"
    }

    expect {:error, :already_forgotten}
  end
end
