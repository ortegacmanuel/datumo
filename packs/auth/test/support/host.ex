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
