defmodule Datumo.Auth.SessionView.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Session"

  alias Datumo.Auth.Events.{SessionEnded, SessionRenewed, SessionStarted}

  scenario "A session in its first week: valid, not yet renewable" do
    given [
      %SessionStarted{
        account_id: "a1",
        fingerprint: "f1",
        started_at: "2026-12-01T10:00:00Z"
      }
    ]

    read %{
      fingerprint: "f1",
      now: "2026-12-03T10:00:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect %{
      account_id: "a1",
      valid: true,
      opened_at: "2026-12-01T10:00:00Z",
      renewable: false
    }
  end

  scenario "Past a week, renewable" do
    given [
      %SessionStarted{
        account_id: "a1",
        fingerprint: "f1",
        started_at: "2026-12-01T10:00:00Z"
      }
    ]

    read %{
      fingerprint: "f1",
      now: "2026-12-09T09:00:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect %{valid: true, renewable: true}
  end

  scenario "A renewed token works for its grace, then not" do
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

    read %{
      fingerprint: "f1",
      now: "2026-12-09T10:01:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect %{account_id: "a1", valid: true, renewable: false}
  end

  scenario "Past the grace, the renewed token is no one's" do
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

    read %{
      fingerprint: "f1",
      now: "2026-12-09T10:03:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect %{account_id: nil, valid: false}
  end

  scenario "The new token is the session now" do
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

    read %{
      fingerprint: "f2",
      now: "2026-12-10T10:00:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect %{account_id: "a1", valid: true, opened_at: "2026-12-09T10:00:00Z"}
  end

  scenario "Signed out, it's no one's" do
    given [
      %SessionStarted{
        account_id: "a1",
        fingerprint: "f1",
        started_at: "2026-12-01T10:00:00Z"
      },
      %SessionEnded{account_id: "a1", fingerprint: "f1", ended_at: "2026-12-02T00:00:00Z"}
    ]

    read %{
      fingerprint: "f1",
      now: "2026-12-03T10:00:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect %{account_id: nil, valid: false}
  end
end
