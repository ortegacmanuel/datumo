defmodule Datumo.Auth.GrantRole do
  @moduledoc "The account gets a role, one of the app's (`roles:`), by its id or its email."
  use Datumo.Command, generated: [:granted_at], optional: [:account_id, :email]

  embedded_schema do
    field :account_id, :string
    field :email, :string
    field :role, :string
    field :granted_at, :string
  end

  def generated(_actor), do: %{granted_at: Datumo.Auth.AccountEvents.now()}

  def changeset(params, generated),
    do: super(params, generated) |> Datumo.Auth.Roles.changeset(params)
end
