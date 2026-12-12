defmodule Datumo.Auth.RevokeApiKey do
  @moduledoc "One of the caller's keys stops working. The account is the actor's."
  use Datumo.Command, generated: [:account_id, :revoked_at]

  alias Datumo.Auth.AccountEvents

  embedded_schema do
    field :key_id, :string
    field :account_id, :string
    field :revoked_at, :string
  end

  def generated(actor), do: %{account_id: actor[:account_id], revoked_at: AccountEvents.now()}
end
