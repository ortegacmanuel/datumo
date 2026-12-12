defmodule Datumo.Auth.RenewSession.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Renew session"

  alias Datumo.Auth.Events.{SessionEnded, SessionRenewed, SessionStarted}
  alias Datumo.Auth.RenewSession

  scenario "Past seven days, the session gets a new token" do
    given [
      %SessionStarted{
        account_id: "a1",
        fingerprint: "f1",
        started_at: "2026-12-01T10:00:00Z"
      }
    ]

    decide %RenewSession{
      previous_fingerprint: "f1",
      fingerprint: "f2",
      renewed_at: "2026-12-09T10:00:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:ok,
            [
              %SessionRenewed{
                account_id: "a1",
                previous_fingerprint: "f1",
                fingerprint: "f2",
                renewed_at: "2026-12-09T10:00:00Z"
              }
            ]}
  end

  scenario "A session younger than seven days isn't due" do
    given [
      %SessionStarted{
        account_id: "a1",
        fingerprint: "f1",
        started_at: "2026-12-01T10:00:00Z"
      }
    ]

    decide %RenewSession{
      previous_fingerprint: "f1",
      fingerprint: "f2",
      renewed_at: "2026-12-03T10:00:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:error, :not_due}
  end

  scenario "A token renewed once isn't renewed again, even within its grace" do
    given [
      %SessionStarted{
        account_id: "a1",
        fingerprint: "f1",
        started_at: "2026-12-01T10:00:00Z"
      },
      %SessionRenewed{
        account_id: "a1",
        previous_fingerprint: "f1",
        fingerprint: "f2",
        renewed_at: "2026-12-09T10:00:00Z"
      }
    ]

    decide %RenewSession{
      previous_fingerprint: "f1",
      fingerprint: "f3",
      renewed_at: "2026-12-09T10:01:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:error, :already_renewed}
  end

  scenario "After thirty days the session is over" do
    given [
      %SessionStarted{
        account_id: "a1",
        fingerprint: "f1",
        started_at: "2026-12-01T10:00:00Z"
      }
    ]

    decide %RenewSession{
      previous_fingerprint: "f1",
      fingerprint: "f2",
      renewed_at: "2026-12-31T10:00:01Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:error, :unknown_session}
  end

  scenario "An ended session isn't renewed" do
    given [
      %SessionStarted{
        account_id: "a1",
        fingerprint: "f1",
        started_at: "2026-12-01T10:00:00Z"
      },
      %SessionEnded{account_id: "a1", fingerprint: "f1", ended_at: "2026-12-05T00:00:00Z"}
    ]

    decide %RenewSession{
      previous_fingerprint: "f1",
      fingerprint: "f2",
      renewed_at: "2026-12-09T10:00:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:error, :unknown_session}
  end
end
