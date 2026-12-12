defmodule Datumo.Erasure.Restrict.Processor do
  @moduledoc """
  Restricts each deferred purpose's values (`Datumo.Store.Personal.restrict/3`,
  recorded in the ledger first when the app has one), then records it.
  (Model version 2.)
  """
  use Datumo.Processor

  alias Datumo.Erasure.RecordRestriction

  @impl true
  def key(row), do: {row.subject_id, row.purpose}

  @impl true
  def work(%{subject_id: id, purpose: purpose}) do
    model = Datumo.Pack.app_model(Datumo.Erasure)

    with :ok <- Datumo.Store.Personal.restrict(model, id, purpose) do
      RecordRestriction.new(%{subject_id: id, purpose: purpose}, %{
        restricted_on: Date.utc_today()
      })
    end
  end
end
