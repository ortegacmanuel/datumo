defmodule Datumo.Auth.ForgetInvitation do
  @moduledoc "Records that a withdrawn invitation's email was forgotten."
  use Datumo.Command, generated: [:forgotten_at]

  embedded_schema do
    field :account_id, :string
    field :invitation_id, :string
    field :forgotten_at, :string
  end

  def generated(_actor), do: %{forgotten_at: Datumo.Auth.AccountEvents.now()}
end
