defmodule Datumo.Erasure.ExtendErasureDeadline do
  @moduledoc """
  Moves the deadline of a person's pending requests to `due_on`, with the
  `reason` the person is told: at most two months more than the one month
  the law gives (Art. 12(3)).
  """
  use Datumo.Command

  embedded_schema do
    field :subject_id, :string
    field :due_on, :date
    field :reason, :string
  end
end
