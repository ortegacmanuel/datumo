defmodule Datumo.Auth.RevokeRole do
  @moduledoc "The account loses a role, by its id or its email."
  use Datumo.Command, generated: [:revoked_at], optional: [:account_id, :email]

  embedded_schema do
    field :account_id, :string
    field :email, :string
    field :role, :string
    field :revoked_at, :string
  end

  def generated(_actor), do: %{revoked_at: Datumo.Auth.AccountEvents.now()}

  def changeset(params, generated),
    do: super(params, generated) |> Datumo.Auth.Roles.changeset(params)
end
