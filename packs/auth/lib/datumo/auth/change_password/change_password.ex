defmodule Datumo.Auth.ChangePassword do
  @moduledoc """
  The caller changes their own password. A sensitive command: it needs the
  current password, or a session opened by signing in (not renewed) less
  than 20 minutes ago (`session_token`, the caller's own). Otherwise
  `{:error, :reauthenticate}`. A current password that's given must be
  right even then: `{:error, :wrong_password}`.

  Then every other session ends, open reset links stop working, and a
  notice mail goes to the account ("Send account email"). With `token` (a
  new one), the device that asked stays signed in on a new session
  (`Datumo.Auth.Plug.change_password/4`).
  """
  use Datumo.Command,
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

  alias Datumo.Auth.{AccountEvents, Password, Session, Token}

  embedded_schema do
    field :account_id, :string
    field :current_password, :string, redact: true
    field :session_token, :string, redact: true
    field :password, :string, redact: true
    field :token, :string, redact: true
    field :locale, :string
    field :password_hash, :string, redact: true
    field :session_fingerprint, :string
    field :fingerprint, :string
    field :request_id, :string
    field :changed_at, :string
    field :rule, :map
  end

  def generated(actor),
    do: %{
      account_id: if(is_map(actor), do: actor[:account_id]),
      request_id: Ecto.UUID.generate(),
      changed_at: AccountEvents.now_precise(),
      rule: Session.rule()
    }

  def changeset(params, generated) do
    generated =
      Map.merge(generated, %{
        session_fingerprint: Token.fingerprint(AccountEvents.param(params, :session_token)),
        fingerprint: Token.fingerprint(AccountEvents.param(params, :token))
      })

    changeset =
      super(params, generated)
      |> Datumo.Auth.RegisterAccount.check_password()

    if changeset.valid?,
      do: put_change(changeset, :password_hash, Password.hash(get_field(changeset, :password))),
      else: changeset
  end
end
