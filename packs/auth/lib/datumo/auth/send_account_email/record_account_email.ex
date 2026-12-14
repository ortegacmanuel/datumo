defmodule Datumo.Auth.RecordAccountEmail do
  @moduledoc """
  What became of an account mail: `outcome` `"sent"` (with the provider's
  id) or `"cancelled"` (with the reason: the account erased, or the
  provider refused it for good).
  """
  use Datumo.Command, generated: [:at], optional: [:provider_id, :reason]

  embedded_schema do
    field :request_id, :string
    field :account_id, :string
    field :kind, :string
    field :outcome, :string
    field :provider_id, :string
    field :reason, :string
    field :at, :string
  end

  def generated(_actor), do: %{at: Datumo.Auth.AccountEvents.now()}

  def changeset(params, generated),
    do: super(params, generated) |> validate_inclusion(:outcome, ~w(sent cancelled))
end
