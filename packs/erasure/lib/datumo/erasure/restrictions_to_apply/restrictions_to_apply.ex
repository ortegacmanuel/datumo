defmodule Datumo.Erasure.RestrictionsToApply do
  @moduledoc """
  The deferred purposes not restricted yet: `%{subject_id:, purpose:}` rows,
  in the order they were deferred. (Model version 2.)
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  @impl true
  def query(_args),
    do: types(~w(datumo.erasure.ErasureDeferred datumo.erasure.ErasureRestricted
               datumo.erasure.ErasureRefused datumo.erasure.ErasureCompleted))

  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(rows, %{"event_type" => "datumo.erasure.ErasureDeferred", "event_data" => d}),
    do: Enum.uniq(rows ++ [%{subject_id: d["subject_id"], purpose: d["purpose"]}])

  def apply_event(rows, %{"event_data" => %{"subject_id" => id, "purpose" => p}}),
    do: Enum.reject(rows, &(&1 == %{subject_id: id, purpose: p}))
end
