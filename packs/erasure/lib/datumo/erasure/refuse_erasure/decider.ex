defmodule Datumo.Erasure.RefuseErasure.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Erasure.Events.ErasureRefused
  alias Datumo.Erasure.{RefuseErasure, SubjectEvents}

  @impl true
  def query(%RefuseErasure{subject_id: id}), do: SubjectEvents.query(id)
  @impl true
  def initial_state, do: SubjectEvents.initial()
  @impl true
  def apply_event(open, record), do: SubjectEvents.apply(open, record)

  @impl true
  def execute(%RefuseErasure{} = cmd, open) do
    if Map.has_key?(open, cmd.purpose),
      do:
        {:ok,
         [
           %ErasureRefused{
             subject_id: cmd.subject_id,
             purpose: cmd.purpose,
             refused_on: cmd.refused_on,
             ground: cmd.ground
           }
         ]},
      else: {:error, :nothing_pending}
  end
end
