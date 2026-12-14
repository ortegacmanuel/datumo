defmodule Datumo.Auth.RegisterAccount do
  @moduledoc """
  An account for an email, with a password. The server fills the id, the
  instant, who registers it (`registered_by`, the actor as the app's
  identity audits it) and the password's hash: the password itself never
  leaves the command.

  Refused by its shape when the email isn't one, when the password breaks
  the rule (`Datumo.Auth.Password`), or when the app's `may_register?/2`
  says this caller may not register this email, or when the app is invite
  only (`sign_up: :invite_only`) and no one signed in or the app itself
  asks. An email another account holds is refused when it's written:
  `{:error, :email_taken}`.
  """
  use Datumo.Command,
    generated: [:account_id, :password_hash, :registered_at, :registered_by],
    optional: [:password_hash]

  alias Datumo.Auth.{AccountEvents, Password}

  embedded_schema do
    field :account_id, :string
    field :email, :string
    field :password, :string, redact: true
    field :password_hash, :string, redact: true
    field :registered_at, :string
    field :registered_by, :map
  end

  def generated(actor),
    do: %{
      account_id: Ecto.UUID.generate(),
      registered_at: AccountEvents.now(),
      registered_by: Datumo.Pack.audit(Datumo.Auth, actor)
    }

  def changeset(params, generated) do
    changeset =
      super(params, generated)
      |> update_change(:email, &String.trim/1)
      |> validate_format(:email, ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/, message: "isn't an email")
      |> validate_length(:email, max: 254)
      |> Datumo.Auth.RegisterAccount.check_password()

    email = get_field(changeset, :email)

    registered_by = get_field(changeset, :registered_by) || %{}

    cond do
      not changeset.valid? ->
        changeset

      # Invite only (`sign_up: :invite_only`): nobody signs up from outside.
      Datumo.Pack.settings(Datumo.Auth)[:sign_up] == :invite_only and
        not Map.has_key?(registered_by, "system") and
          not Map.has_key?(registered_by, "account_id") ->
        add_error(changeset, :email, "sign-up is by invitation only", validation: :invite_only)

      not Datumo.Pack.hook(Datumo.Auth, :may_register?, [
        get_field(changeset, :registered_by),
        email
      ]) ->
        add_error(changeset, :email, "may not be registered by this caller")

      true ->
        put_change(changeset, :password_hash, Password.hash(get_field(changeset, :password)))
    end
  end

  @doc false
  # The password rule, with the app's `weak_password?/2`; the email is its
  # context.
  def check_password(changeset) do
    password = get_field(changeset, :password)
    email = get_field(changeset, :email)
    weak? = &Datumo.Pack.hook(Datumo.Auth, :weak_password?, [&1, email])

    case password && Password.check(password, Datumo.Pack.settings(Datumo.Auth), weak?) do
      nil -> changeset
      :ok -> changeset
      {:error, reason} -> add_error(changeset, :password, message(reason), validation: reason)
    end
  end

  defp message(:password_too_short), do: "is too short"
  defp message(:password_too_long), do: "is too long"
  defp message(:password_too_common), do: "is too common"
end
