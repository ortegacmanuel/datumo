defmodule Datumo.Erasure.Erase.Processor do
  @moduledoc """
  Erases each row of "Erasures to do": the person's values for the purpose
  (`Datumo.Store.Personal.erase/3`, recorded in the ledger first when the
  app has one), then the app's `notify_recipients/1` hook, then
  `CompleteErasure`. A failure is tried again later; the row stays to do.
  """
  use Datumo.Processor

  alias Datumo.Erasure.CompleteErasure

  @impl true
  def todo_args, do: Date.utc_today()

  @impl true
  def key(row), do: {row.subject_id, row.purpose}

  @impl true
  def work(%{subject_id: id, purpose: purpose}) do
    model = Datumo.Pack.app_model(Datumo.Erasure)

    with :ok <- Datumo.Store.Personal.erase(model, id, purpose),
         :ok <-
           Datumo.Pack.hook(Datumo.Erasure, :notify_recipients, [
             %{subject_id: id, purpose: purpose}
           ]) do
      CompleteErasure.new(%{subject_id: id, purpose: purpose}, %{completed_on: Date.utc_today()})
    end
  end
end
