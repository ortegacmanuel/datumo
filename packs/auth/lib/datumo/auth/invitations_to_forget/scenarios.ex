defmodule Datumo.Auth.InvitationsToForget.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Invitations to forget"

  alias Datumo.Auth.Events.{InvitationForgotten, InvitationWithdrawn}

  scenario "A withdrawn invitation is to forget until it's forgotten" do
    given [
      %InvitationWithdrawn{
        account_id: "a1",
        invitation_id: "i1",
        withdrawn_at: "2026-12-14T10:00:00Z"
      },
      %InvitationWithdrawn{
        account_id: "a2",
        invitation_id: "i2",
        withdrawn_at: "2026-12-14T10:00:00Z"
      },
      %InvitationForgotten{
        account_id: "a2",
        invitation_id: "i2",
        forgotten_at: "2026-12-14T10:00:01Z"
      }
    ]

    read nil

    expect [%{account_id: "a1", invitation_id: "i1"}]
  end
end
