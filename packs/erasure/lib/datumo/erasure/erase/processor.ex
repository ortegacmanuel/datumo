defmodule Datumo.Erasure.Erase.Processor do
  @moduledoc """
  Erases each row of "Erasures to do": the app's `notify_subject/1` hook
  when its version asks for it (3), then the person's values for the purpose
  (`Datumo.Store.Personal.erase/3`, recorded in the ledger first when the
  app has one), then the app's `notify_recipients/1` hook, then
  `CompleteErasure`. A failure is tried again later; the row stays to do.
  """
  use Datumo.Processor

  alias Datumo.Erasure.CompleteErasure

  @impl true
  def todo_args, do: %{today: Date.utc_today()}

  @impl true
  def key(row), do: {row.subject_id, row.purpose}

  @impl true
  def work(%{subject_id: id, purpose: purpose}) do
    model = Datumo.Pack.app_model(Datumo.Erasure)

    with :ok <- notify_subject(%{subject_id: id, purpose: purpose}),
         :ok <- Datumo.Store.Personal.erase(model, id, purpose),
         :ok <-
           Datumo.Pack.hook(Datumo.Erasure, :notify_recipients, [
             %{subject_id: id, purpose: purpose}
           ]) do
      CompleteErasure.new(%{subject_id: id, purpose: purpose}, %{completed_on: Date.utc_today()})
    end
  end

  # Version 3 asks the app to tell the person, while it still can.
  defp notify_subject(row) do
    if {:notify_subject, 1} in Datumo.Pack.hooks(Datumo.Erasure, version()),
      do: Datumo.Pack.hook(Datumo.Erasure, :notify_subject, [row]),
      else: :ok
  end

  defp version do
    Datumo.Pack.model(Datumo.Erasure).packs
    |> Enum.find_value(&(&1.module == Datumo.Erasure && &1.version))
  end
end
