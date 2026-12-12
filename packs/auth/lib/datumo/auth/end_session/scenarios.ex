defmodule Datumo.Auth.EndSession.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "End session"

  alias Datumo.Auth.EndSession
  alias Datumo.Auth.Events.{SessionEnded, SessionStarted}

  scenario "Signing out ends the session" do
    given [
      %SessionStarted{account_id: "a1", fingerprint: "f1", started_at: "2026-12-12T10:00:00Z"}
    ]

    decide %EndSession{
      fingerprint: "f1",
      ended_at: "2026-12-12T18:00:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:ok,
            [%SessionEnded{account_id: "a1", fingerprint: "f1", ended_at: "2026-12-12T18:00:00Z"}]}
  end

  scenario "A token without a session ends nothing" do
    given []

    decide %EndSession{
      fingerprint: "f1",
      ended_at: "2026-12-12T18:00:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:error, :unknown_session}
  end
end
