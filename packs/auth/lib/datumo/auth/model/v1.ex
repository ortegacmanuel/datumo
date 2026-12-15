defmodule Datumo.Auth.Model.V1 do
  @moduledoc """
  The auth pack's model, version 1: accounts, sessions, API keys and roles.
  An app brings it in with `pack Datumo.Auth, version: 1, …`; its slices
  join the app's model as `datumo.auth/<name>`.
  """
  use Datumo.Model, name: "Auth"

  alias Datumo.Auth, as: A
  alias Datumo.Auth.Events, as: E

  # The app declares it too (`mix datumo.check` says so): its email and
  # password hash are the account's, erased on request.
  personal_purposes do
    purpose :account, erase: :on_request
  end

  @account [
    email: [subject: :account_id, purpose: :account, unique: true],
    password_hash: [subject: :account_id, purpose: :account]
  ]

  chapter "Accounts" do
    state_change "Register account" do
      command A.RegisterAccount,
        fields: [
          account_id: :string,
          email: :string,
          password: :string,
          password_hash: :string,
          registered_at: :string,
          registered_by: :map
        ],
        generated: [:account_id, :password_hash, :registered_at, :registered_by],
        optional: [:password_hash]

      decider A.RegisterAccount.Decider

      refusals email_taken: "That email already has an account.",
               account_exists: "That account exists already."

      event E.AccountRegistered,
        fields: [
          account_id: :string,
          email: :string,
          password_hash: :string,
          registered_at: :string
        ],
        tags: ["datumo.auth.account": [:account_id]],
        personal: @account

      scenarios A.RegisterAccount.Scenarios
    end

    state_change "Import account" do
      command A.ImportAccount,
        fields: [
          account_id: :string,
          email: :string,
          password_hash: :string,
          registered_at: :string,
          imported_from: :string
        ]

      decider A.ImportAccount.Decider

      refusals account_exists: "That account exists already."

      event E.AccountImported,
        fields: [
          account_id: :string,
          email: :string,
          password_hash: :string,
          registered_at: :string,
          imported_from: :string
        ],
        tags: ["datumo.auth.account": [:account_id]],
        personal: @account

      scenarios A.ImportAccount.Scenarios
    end

    state_view "Account" do
      read_model A.Account

      reads [
        E.AccountRegistered,
        E.AccountImported,
        E.PasswordRehashed,
        E.RoleGranted,
        E.RoleRevoked
      ]

      scenarios A.Account.Scenarios
    end
  end

  chapter "Sessions" do
    state_change "Start session" do
      command A.StartSession,
        fields: [
          email: :string,
          password: :string,
          token: :string,
          account_id: :string,
          fingerprint: :string,
          started_at: :string
        ],
        generated: [:account_id, :fingerprint, :started_at],
        optional: [:account_id, :password, :token]

      decider A.StartSession.Decider

      refusals invalid_credentials: "That email and password don't match an account."

      event E.SessionStarted,
        fields: [account_id: :string, fingerprint: :string, started_at: :string],
        tags: ["datumo.auth.account": [:account_id], "datumo.auth.session": [:fingerprint]]

      event E.PasswordRehashed,
        fields: [account_id: :string, password_hash: :string, rehashed_at: :string],
        tags: ["datumo.auth.account": [:account_id]],
        personal: [password_hash: [subject: :account_id, purpose: :account]]

      scenarios A.StartSession.Scenarios
    end

    state_change "Renew session" do
      command A.RenewSession,
        fields: [
          previous_token: :string,
          token: :string,
          previous_fingerprint: :string,
          fingerprint: :string,
          renewed_at: :string,
          rule: :map
        ],
        generated: [:previous_fingerprint, :fingerprint, :renewed_at, :rule],
        optional: [:previous_token, :token]

      decider A.RenewSession.Decider

      refusals not_due: "This session isn't due for renewal yet.",
               already_renewed: "This session was renewed already.",
               unknown_session: "There's no such session."

      event E.SessionRenewed,
        fields: [
          account_id: :string,
          previous_fingerprint: :string,
          fingerprint: :string,
          renewed_at: :string
        ],
        tags: [
          "datumo.auth.account": [:account_id],
          "datumo.auth.session": [:previous_fingerprint],
          "datumo.auth.session": [:fingerprint]
        ]

      scenarios A.RenewSession.Scenarios
    end

    state_change "End session" do
      command A.EndSession,
        fields: [token: :string, fingerprint: :string, ended_at: :string, rule: :map],
        generated: [:fingerprint, :ended_at, :rule],
        optional: [:token]

      decider A.EndSession.Decider

      refusals unknown_session: "There's no such session."

      event E.SessionEnded,
        fields: [account_id: :string, fingerprint: :string, ended_at: :string],
        tags: ["datumo.auth.account": [:account_id], "datumo.auth.session": [:fingerprint]]

      scenarios A.EndSession.Scenarios
    end

    state_view "Session" do
      read_model A.SessionView
      reads [E.SessionStarted, E.SessionRenewed, E.SessionEnded]
      scenarios A.SessionView.Scenarios
    end
  end

  chapter "API keys" do
    state_change "Issue API key" do
      command A.IssueApiKey,
        fields: [
          key_id: :string,
          account_id: :string,
          name: :string,
          token: :string,
          fingerprint: :string,
          issued_at: :string,
          issued_with_key: :string
        ],
        generated: [:key_id, :account_id, :fingerprint, :issued_at, :issued_with_key],
        optional: [:token, :fingerprint, :issued_with_key, :name]

      decider A.IssueApiKey.Decider

      refusals key_cannot_issue_keys: "An API key can't issue keys: sign in to issue one.",
               name_required: "An API key needs a name.",
               token_required: "An API key needs a token.",
               token_repeated: "That token is in use already."

      event E.ApiKeyIssued,
        fields: [
          key_id: :string,
          account_id: :string,
          name: :string,
          fingerprint: :string,
          issued_at: :string
        ],
        tags: [
          "datumo.auth.account": [:account_id],
          "datumo.auth.key": [:key_id],
          "datumo.auth.token": [:fingerprint]
        ]

      scenarios A.IssueApiKey.Scenarios
    end

    state_change "Revoke API key" do
      command A.RevokeApiKey,
        fields: [key_id: :string, account_id: :string, revoked_at: :string],
        generated: [:account_id, :revoked_at]

      decider A.RevokeApiKey.Decider

      refusals unknown_key: "There's no such API key.",
               already_revoked: "That API key was revoked already."

      event E.ApiKeyRevoked,
        fields: [key_id: :string, account_id: :string, fingerprint: :string, revoked_at: :string],
        tags: [
          "datumo.auth.account": [:account_id],
          "datumo.auth.key": [:key_id],
          "datumo.auth.token": [:fingerprint]
        ]

      scenarios A.RevokeApiKey.Scenarios
    end

    state_view "API keys" do
      read_model A.ApiKeys
      reads [E.ApiKeyIssued, E.ApiKeyRevoked]
      scenarios A.ApiKeys.Scenarios
    end

    state_view "Key caller" do
      read_model A.KeyCaller
      reads [E.ApiKeyIssued, E.ApiKeyRevoked]
      scenarios A.KeyCaller.Scenarios
    end
  end

  chapter "Roles" do
    state_change "Grant role" do
      command A.GrantRole,
        fields: [account_id: :string, email: :string, role: :string, granted_at: :string],
        generated: [:granted_at],
        optional: [:account_id, :email]

      decider A.GrantRole.Decider

      refusals already_granted: "The account has that role already.",
               unknown_account: "There's no such account."

      event E.RoleGranted,
        fields: [account_id: :string, role: :string, granted_at: :string],
        tags: ["datumo.auth.account": [:account_id]]

      scenarios A.GrantRole.Scenarios
    end

    state_change "Revoke role" do
      command A.RevokeRole,
        fields: [account_id: :string, email: :string, role: :string, revoked_at: :string],
        generated: [:revoked_at],
        optional: [:account_id, :email]

      decider A.RevokeRole.Decider

      refusals not_granted: "The account doesn't have that role.",
               unknown_account: "There's no such account."

      event E.RoleRevoked,
        fields: [account_id: :string, role: :string, revoked_at: :string],
        tags: ["datumo.auth.account": [:account_id]]

      scenarios A.RevokeRole.Scenarios
    end
  end
end
