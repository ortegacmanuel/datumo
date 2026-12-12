defmodule Datumo.Erasure.Erase.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Erasure.Events.ErasureCompleted
  alias Datumo.Erasure.{CompleteErasure, SubjectEvents}

  @impl true
  def query(%CompleteErasure{subject_id: id}), do: SubjectEvents.query(id)
  @impl true
  def initial_state, do: SubjectEvents.initial()
  @impl true
  def apply_event(open, record), do: SubjectEvents.apply(open, record)

  @impl true
  def execute(%CompleteErasure{} = cmd, open) do
    if Map.has_key?(open, cmd.purpose),
      do:
        {:ok,
         [
           %ErasureCompleted{
             subject_id: cmd.subject_id,
             purpose: cmd.purpose,
             completed_on: cmd.completed_on
           }
         ]},
      else: {:error, :nothing_to_complete}
  end
end
