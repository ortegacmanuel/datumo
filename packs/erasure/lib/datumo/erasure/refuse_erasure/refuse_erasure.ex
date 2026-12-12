defmodule Datumo.Erasure.RefuseErasure do
  @moduledoc """
  Refuses a pending request for a purpose, with the `ground` the person is
  told (an exception of Art. 17(3): legal claims, a legal obligation…).
  """
  use Datumo.Command, generated: [:refused_on]

  embedded_schema do
    field :subject_id, :string
    field :purpose, :string
    field :ground, :string
    field :refused_on, :date
  end

  def generated(_actor), do: %{refused_on: Date.utc_today()}
end
