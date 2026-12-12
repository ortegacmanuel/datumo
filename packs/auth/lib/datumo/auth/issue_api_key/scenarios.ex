defmodule Datumo.Auth.IssueApiKey.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Issue API key"

  alias Datumo.Auth.Events.ApiKeyIssued
  alias Datumo.Auth.IssueApiKey

  scenario "A key for one of the account's programs" do
    given []

    decide %IssueApiKey{
      key_id: "k1",
      account_id: "a1",
      name: " ERP sync ",
      fingerprint: "t1",
      issued_at: "2026-12-12T10:00:00Z"
    }

    expect {:ok,
            [
              %ApiKeyIssued{
                key_id: "k1",
                account_id: "a1",
                name: "ERP sync",
                fingerprint: "t1",
                issued_at: "2026-12-12T10:00:00Z"
              }
            ]}
  end

  scenario "A key doesn't issue keys" do
    given []

    decide %IssueApiKey{
      key_id: "k1",
      account_id: "a1",
      name: " ERP sync ",
      fingerprint: "t1",
      issued_at: "2026-12-12T10:00:00Z",
      issued_with_key: "k0"
    }

    expect {:error, :key_cannot_issue_keys}
  end

  scenario "A key has a name" do
    given []

    decide %IssueApiKey{
      key_id: "k1",
      account_id: "a1",
      name: "",
      fingerprint: "t1",
      issued_at: "2026-12-12T10:00:00Z"
    }

    expect {:error, :name_required}
  end

  scenario "Without a token there's no key" do
    given []

    decide %IssueApiKey{
      key_id: "k1",
      account_id: "a1",
      name: " ERP sync ",
      fingerprint: nil,
      issued_at: "2026-12-12T10:00:00Z"
    }

    expect {:error, :token_required}
  end

  scenario "A token already used for a key isn't used again" do
    given [
      %ApiKeyIssued{
        key_id: "k0",
        account_id: "a2",
        name: "x",
        fingerprint: "t1",
        issued_at: "2026-12-01T00:00:00Z"
      }
    ]

    decide %IssueApiKey{
      key_id: "k1",
      account_id: "a1",
      name: " ERP sync ",
      fingerprint: "t1",
      issued_at: "2026-12-12T10:00:00Z"
    }

    expect {:error, :token_repeated}
  end
end
