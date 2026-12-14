defmodule Datumo.Auth.SendAccountEmail.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Send account email"

  alias Datumo.Auth.Events.{AccountEmailCancelled, AccountEmailSent}
  alias Datumo.Auth.RecordAccountEmail

  scenario "A mail handed to the provider is recorded as sent, with its id there" do
    given []

    decide %RecordAccountEmail{
      request_id: "r1",
      account_id: "a1",
      kind: "password_reset",
      outcome: "sent",
      provider_id: "lm-123",
      at: "2026-12-14T10:00:00Z"
    }

    expect {:ok,
            [
              %AccountEmailSent{
                request_id: "r1",
                account_id: "a1",
                kind: "password_reset",
                provider_id: "lm-123"
              }
            ]}
  end

  scenario "An erased account's mail is cancelled" do
    given []

    decide %RecordAccountEmail{
      request_id: "r1",
      account_id: "a1",
      kind: "invitation",
      outcome: "cancelled",
      reason: "erased",
      at: "2026-12-14T10:00:00Z"
    }

    expect {:ok, [%AccountEmailCancelled{request_id: "r1", kind: "invitation", reason: "erased"}]}
  end

  scenario "Recorded once: a retry after a crash writes nothing new" do
    given [
      %AccountEmailSent{
        request_id: "r1",
        account_id: "a1",
        kind: "password_reset",
        provider_id: "lm-123",
        sent_at: "2026-12-14T10:00:00Z"
      }
    ]

    decide %RecordAccountEmail{
      request_id: "r1",
      account_id: "a1",
      kind: "password_reset",
      outcome: "sent",
      provider_id: "lm-124",
      at: "2026-12-14T10:00:05Z"
    }

    expect {:error, :already_recorded}
  end
end
