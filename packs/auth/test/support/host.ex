# An app that brings the auth pack in: its own identity is the pack's, and
# its one role is :admin.
defmodule Host do
  @moduledoc false
  def store, do: :persistent_term.get({__MODULE__, :store})
end

defmodule Host.Packs.Auth do
  @moduledoc false
  # Admins register accounts; so does the app itself (its sign-up screen).
  def may_register?(%{"system" => true}, _email), do: true
  def may_register?(%{"roles" => roles}, _email), do: "admin" in roles
  def may_register?(_registered_by, _email), do: false

  # A common one, and none built from the email's name.
  def weak_password?(password, email) do
    p = String.downcase(password)
    name = email |> to_string() |> String.split("@") |> hd() |> String.downcase()
    p in ["passwordpassword123", "123456789012345"] or (name != "" and String.contains?(p, name))
  end
end

defmodule Host.Model do
  @moduledoc false
  use Datumo.Model, name: "Host", store: {Host, :store, []}, identity: Datumo.Auth.Identity

  pack Datumo.Auth,
    version: 1,
    hooks: Host.Packs.Auth,
    roles: [:admin],
    labels: [chapter: "Cuentas y acceso", "Start session": "Iniciar sesión"],
    access: [
      "Register account": :admin,
      "Import account": :admin,
      Account: :signed_in,
      "Start session": :public,
      "End session": :public,
      "Issue API key": :signed_in,
      "Revoke API key": :signed_in,
      "API keys": :signed_in,
      "Grant role": :admin,
      "Revoke role": :admin
    ]

  personal_purposes do
    purpose :account, erase: :on_request
  end
end

# The same app on model version 2: invitations, resets, the account mails.
defmodule HostV2 do
  @moduledoc false
  def store, do: :persistent_term.get({__MODULE__, :store})
end

defmodule HostV2.Packs.Auth do
  @moduledoc false
  defdelegate may_register?(by, email), to: Host.Packs.Auth
  defdelegate weak_password?(password, email), to: Host.Packs.Auth

  # The app's routes for the links.
  def link("invitation", token), do: "https://host.example/invitation/#{token}"
  def link("password_reset", token), do: "https://host.example/reset/#{token}"

  # The app's mails: plain text, in its language.
  def email(kind, assigns) do
    Swoosh.Email.new(subject: "[host] #{kind}", text_body: body(kind, assigns))
  end

  defp body("invitation", a), do: "Te han invitado: #{a.link} (hasta #{a.expires_at})"
  defp body("password_reset", a), do: "Cambia tu contraseña: #{a.link}"
  defp body(kind, _a), do: "Aviso: #{kind}"
end

defmodule HostV2.Model do
  @moduledoc false
  use Datumo.Model, name: "HostV2", store: {HostV2, :store, []}, identity: Datumo.Auth.Identity

  pack Datumo.Auth,
    version: 2,
    hooks: HostV2.Packs.Auth,
    roles: [:admin],
    access: [
      "Register account": :public,
      "Import account": :admin,
      Account: :signed_in,
      "Start session": :public,
      "End session": :public,
      "Revoke sessions": :signed_in,
      "Issue API key": :signed_in,
      "Revoke API key": :signed_in,
      "API keys": :signed_in,
      "Grant role": :admin,
      "Revoke role": :admin,
      "Invite account": :signed_in,
      "Accept invitation": :public,
      "Withdraw invitation": :signed_in,
      "Change password": :signed_in,
      "Request password reset": :public,
      "Reset password": :public
    ]

  personal_purposes do
    purpose :account, erase: :on_request
  end
end

# The same app on model version 3: version 2, "Pending invitations" and "Account link".
defmodule HostV3 do
  @moduledoc false
  def store, do: :persistent_term.get({__MODULE__, :store})
end

defmodule HostV3.Model do
  @moduledoc false
  use Datumo.Model, name: "HostV3", store: {HostV3, :store, []}, identity: Datumo.Auth.Identity

  pack Datumo.Auth,
    version: 3,
    hooks: HostV2.Packs.Auth,
    roles: [:admin],
    access: [
      "Register account": :public,
      "Import account": :admin,
      Account: :signed_in,
      "Start session": :public,
      "End session": :public,
      "Revoke sessions": :signed_in,
      "Issue API key": :signed_in,
      "Revoke API key": :signed_in,
      "API keys": :signed_in,
      "Grant role": :admin,
      "Revoke role": :admin,
      "Invite account": :admin,
      "Accept invitation": :public,
      "Withdraw invitation": :admin,
      "Pending invitations": :admin,
      "Account link": :public,
      "Change password": :signed_in,
      "Request password reset": :public,
      "Reset password": :public
    ]

  personal_purposes do
    purpose :account, erase: :on_request
  end
end
