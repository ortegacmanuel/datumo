defmodule Datumo.Erasure.CompleteErasure do
  @moduledoc "Records that the person's values for the purpose were erased."
  use Datumo.Command, generated: [:completed_on]

  embedded_schema do
    field :subject_id, :string
    field :purpose, :string
    field :completed_on, :date
  end

  def generated(_actor), do: %{completed_on: Date.utc_today()}
end
