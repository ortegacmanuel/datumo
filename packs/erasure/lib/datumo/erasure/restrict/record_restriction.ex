defmodule Datumo.Erasure.RecordRestriction do
  @moduledoc "Records that a deferred purpose's values are restricted."
  use Datumo.Command, generated: [:restricted_on]

  embedded_schema do
    field :subject_id, :string
    field :purpose, :string
    field :restricted_on, :date
  end

  def generated(_actor), do: %{restricted_on: Date.utc_today()}
end
