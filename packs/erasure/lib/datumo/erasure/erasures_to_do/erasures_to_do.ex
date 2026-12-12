defmodule Datumo.Erasure.ErasuresToDo do
  @moduledoc """
  What's to erase on a day (`args`, a `Date`; `nil` is today): each
  requested purpose not done yet, and each deferred one whose date has come.
  A row: `%{subject_id:, purpose:, received_on:, due_on:, late:}`, the
  earliest due first. `late` once the day is past `due_on`.
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  alias Datumo.Erasure.{Rules, SubjectEvents}

  @impl true
  def query(_args),
    do: types(~w(datumo.erasure.ErasureRequested datumo.erasure.ErasureDeferred
               datumo.erasure.ErasureExtended datumo.erasure.ErasureRefused
               datumo.erasure.ErasureCompleted))

  @impl true
  def initial_state, do: %{}

  @impl true
  def apply_event(state, %{"event_data" => %{"subject_id" => id}} = record),
    do: Map.put(state, id, SubjectEvents.apply(Map.get(state, id, %{}), record))

  @impl true
  def project(state, day) do
    day = day || Date.utc_today()

    for {id, open} <- state,
        {purpose, o} <- open,
        o.kind == :requested or Date.compare(o.until, day) != :gt do
      due = o.due_on || Rules.plus(o.until, [1, "months"])

      %{
        subject_id: id,
        purpose: purpose,
        received_on: o.received_on,
        due_on: due,
        late: Date.compare(day, due) == :gt
      }
    end
    |> Enum.sort_by(&{&1.due_on, &1.subject_id, &1.purpose}, fn {a, x, p}, {b, y, q} ->
      case Date.compare(a, b) do
        :lt -> true
        :gt -> false
        :eq -> {x, p} <= {y, q}
      end
    end)
  end
end
