defmodule Datumo.Auth.Model.V3 do
  @moduledoc """
  The auth pack's model, version 3: version 2, and two views. "Pending
  invitations", the invitations not accepted or withdrawn yet (for the
  screen that invites, to show them and invite again or withdraw). "Account
  link", what a mailed link is worth now (for the page it opens, to show
  the form only when the link works). No new event; an app moves with
  `pack Datumo.Auth, version: 3, …`.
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

    state_change "Invite account" do
      command A.InviteAccount,
        fields: [
          email: :string,
          roles: {:array, :string},
          context: :map,
          locale: :string,
          account_id: :string,
          invitation_id: :string,
          fingerprint: :string,
          expires_at: :string,
          invited_by: :map,
          invited_at: :string
        ],
        generated: [
          :account_id,
          :invitation_id,
          :fingerprint,
          :expires_at,
          :invited_by,
          :invited_at
        ],
        optional: [:roles, :context, :locale]

      decider A.InviteAccount.Decider

      refusals account_exists: "That account exists already.",
               invitation_being_withdrawn:
                 "That invitation is being withdrawn: invite again in a moment.",
               invited_elsewhere: "That email has a pending invitation from someone else."

      event E.InvitationSent,
        fields: [
          account_id: :string,
          invitation_id: :string,
          email: :string,
          fingerprint: :string,
          roles: {:array, :string},
          context: :map,
          locale: :string,
          expires_at: :string,
          invited_by: :map,
          invited_at: :string
        ],
        tags: [
          "datumo.auth.account": [:account_id],
          "datumo.auth.request": [:invitation_id],
          "datumo.auth.link": [:fingerprint]
        ],
        personal: [email: [subject: :account_id, purpose: :account, unique: true]]

      scenarios A.InviteAccount.Scenarios
    end

    state_change "Accept invitation" do
      command A.AcceptInvitation,
        fields: [
          token: :string,
          password: :string,
          fingerprint: :string,
          password_hash: :string,
          accepted_at: :string
        ],
        generated: [:fingerprint, :password_hash, :accepted_at],
        optional: [:token, :fingerprint, :password_hash]

      decider A.AcceptInvitation.Decider

      refusals invalid_link: "That link isn't valid.",
               link_expired: "That link has expired: ask for a new one.",
               already_accepted: "That invitation was accepted already."

      event E.InvitationAccepted,
        fields: [
          account_id: :string,
          invitation_id: :string,
          password_hash: :string,
          context: :map,
          accepted_at: :string
        ],
        tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:invitation_id]],
        personal: [password_hash: [subject: :account_id, purpose: :account]]

      event E.RoleGranted

      scenarios A.AcceptInvitation.Scenarios
    end

    state_change "Withdraw invitation" do
      command A.WithdrawInvitation,
        fields: [account_id: :string, withdrawn_at: :string],
        generated: [:withdrawn_at]

      decider A.WithdrawInvitation.Decider

      refusals no_pending_invitation: "There's no pending invitation for that email."

      event E.InvitationWithdrawn,
        fields: [account_id: :string, invitation_id: :string, withdrawn_at: :string],
        tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:invitation_id]]

      scenarios A.WithdrawInvitation.Scenarios
    end

    state_view "Pending invitations" do
      read_model A.PendingInvitations
      reads [E.InvitationSent, E.InvitationAccepted, E.InvitationWithdrawn]
      scenarios A.PendingInvitations.Scenarios
    end

    state_view "Account link" do
      read_model A.AccountLink

      reads [
        E.AccountRegistered,
        E.AccountImported,
        E.InvitationSent,
        E.InvitationAccepted,
        E.InvitationWithdrawn,
        E.PasswordResetRequested,
        E.PasswordReset,
        E.PasswordChanged
      ]

      scenarios A.AccountLink.Scenarios
    end

    state_view "Invitations to forget" do
      read_model A.InvitationsToForget
      reads [E.InvitationWithdrawn, E.InvitationForgotten]
      scenarios A.InvitationsToForget.Scenarios
    end

    automation "Forget withdrawn invitation" do
      processor A.ForgetInvitation.Processor, name: "Invitation forgetter"
      todo "Invitations to forget"

      command A.ForgetInvitation,
        fields: [account_id: :string, invitation_id: :string, forgotten_at: :string],
        generated: [:forgotten_at]

      decider A.ForgetInvitation.Decider

      event E.InvitationForgotten,
        fields: [account_id: :string, invitation_id: :string, forgotten_at: :string],
        tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:invitation_id]]

      scenarios A.ForgetInvitation.Scenarios
    end

    state_view "Account" do
      read_model A.Account

      reads [
        E.AccountRegistered,
        E.AccountImported,
        E.PasswordRehashed,
        E.RoleGranted,
        E.RoleRevoked,
        E.InvitationSent,
        E.InvitationAccepted,
        E.InvitationWithdrawn,
        E.InvitationForgotten,
        E.SessionsRevoked,
        E.PasswordChanged,
        E.PasswordResetRequested,
        E.PasswordReset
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

    state_change "Revoke sessions" do
      command A.RevokeSessions,
        fields: [
          account_id: :string,
          reason: :string,
          token: :string,
          fingerprint: :string,
          revoked_at: :string
        ],
        generated: [:fingerprint, :revoked_at],
        optional: [:token, :fingerprint, :reason]

      decider A.RevokeSessions.Decider

      refusals unknown_account: "There's no such account."

      event E.SessionsRevoked,
        fields: [account_id: :string, before: :string, reason: :string],
        tags: ["datumo.auth.account": [:account_id]]

      event E.SessionStarted

      scenarios A.RevokeSessions.Scenarios
    end

    state_view "Session" do
      read_model A.SessionView
      reads [E.SessionStarted, E.SessionRenewed, E.SessionEnded]
      scenarios A.SessionView.Scenarios
    end
  end

  chapter "Passwords" do
    state_change "Change password" do
      command A.ChangePassword,
        fields: [
          account_id: :string,
          current_password: :string,
          session_token: :string,
          password: :string,
          token: :string,
          locale: :string,
          password_hash: :string,
          session_fingerprint: :string,
          fingerprint: :string,
          request_id: :string,
          changed_at: :string,
          rule: :map
        ],
        generated: [
          :account_id,
          :password_hash,
          :session_fingerprint,
          :fingerprint,
          :request_id,
          :changed_at,
          :rule
        ],
        optional: [
          :current_password,
          :session_token,
          :session_fingerprint,
          :token,
          :fingerprint,
          :password_hash,
          :locale
        ]

      decider A.ChangePassword.Decider

      refusals reauthenticate: "Sign in again to change your password.",
               wrong_password: "That isn't your current password."

      event E.PasswordChanged,
        fields: [
          account_id: :string,
          request_id: :string,
          password_hash: :string,
          locale: :string,
          changed_at: :string
        ],
        tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:request_id]],
        personal: [password_hash: [subject: :account_id, purpose: :account]]

      event E.SessionsRevoked
      event E.SessionStarted

      scenarios A.ChangePassword.Scenarios
    end

    state_change "Request password reset" do
      command A.RequestPasswordReset,
        fields: [
          email: :string,
          locale: :string,
          account_id: :string,
          request_id: :string,
          fingerprint: :string,
          requested_at: :string,
          expires_at: :string
        ],
        generated: [:account_id, :request_id, :fingerprint, :requested_at, :expires_at],
        optional: [:account_id, :locale]

      decider A.RequestPasswordReset.Decider

      event E.PasswordResetRequested,
        fields: [
          account_id: :string,
          request_id: :string,
          fingerprint: :string,
          locale: :string,
          expires_at: :string,
          requested_at: :string
        ],
        tags: [
          "datumo.auth.account": [:account_id],
          "datumo.auth.request": [:request_id],
          "datumo.auth.link": [:fingerprint]
        ]

      event E.PasswordResetDeclined,
        fields: [request_id: :string, reason: :string, requested_at: :string],
        tags: ["datumo.auth.request": [:request_id]]

      scenarios A.RequestPasswordReset.Scenarios
    end

    state_change "Reset password" do
      command A.ResetPassword,
        fields: [
          token: :string,
          password: :string,
          fingerprint: :string,
          password_hash: :string,
          reset_at: :string
        ],
        generated: [:fingerprint, :password_hash, :reset_at],
        optional: [:token, :fingerprint, :password_hash]

      decider A.ResetPassword.Decider

      refusals invalid_link: "That link isn't valid.",
               link_expired: "That link has expired: ask for a new one."

      event E.PasswordReset,
        fields: [
          account_id: :string,
          request_id: :string,
          password_hash: :string,
          locale: :string,
          reset_at: :string
        ],
        tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:request_id]],
        personal: [password_hash: [subject: :account_id, purpose: :account]]

      event E.SessionsRevoked

      scenarios A.ResetPassword.Scenarios
    end
  end

  chapter "Account emails" do
    state_view "Account emails to send" do
      read_model A.AccountEmails

      reads [
        E.InvitationSent,
        E.InvitationAccepted,
        E.InvitationWithdrawn,
        E.PasswordResetRequested,
        E.PasswordReset,
        E.PasswordChanged,
        E.AccountEmailSent,
        E.AccountEmailCancelled
      ]

      scenarios A.AccountEmails.Scenarios
    end

    automation "Send account email" do
      processor A.SendAccountEmail.Processor, name: "Account mailer"
      todo "Account emails to send"

      command A.RecordAccountEmail,
        fields: [
          request_id: :string,
          account_id: :string,
          kind: :string,
          outcome: :string,
          provider_id: :string,
          reason: :string,
          at: :string
        ],
        generated: [:at],
        optional: [:provider_id, :reason]

      decider A.SendAccountEmail.Decider

      event E.AccountEmailSent,
        fields: [
          request_id: :string,
          account_id: :string,
          kind: :string,
          provider_id: :string,
          sent_at: :string
        ],
        tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:request_id]]

      event E.AccountEmailCancelled,
        fields: [
          request_id: :string,
          account_id: :string,
          kind: :string,
          reason: :string,
          cancelled_at: :string
        ],
        tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:request_id]]

      scenarios A.SendAccountEmail.Scenarios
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

    state_view "Role holders" do
      read_model A.RoleHolders
      reads [E.RoleGranted, E.RoleRevoked]
      scenarios A.RoleHolders.Scenarios
    end
  end
end
