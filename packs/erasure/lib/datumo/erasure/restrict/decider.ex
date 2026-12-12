defmodule Datumo.Erasure.Restrict.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Erasure.Events.ErasureRestricted
  alias Datumo.Erasure.{RecordRestriction, SubjectEvents}

  @impl true
  def query(%RecordRestriction{subject_id: id}), do: SubjectEvents.query(id)
  @impl true
  def initial_state, do: SubjectEvents.initial()
  @impl true
  def apply_event(open, record), do: SubjectEvents.apply(open, record)

  @impl true
  def execute(%RecordRestriction{} = cmd, open) do
    case open[cmd.purpose] do
      %{kind: :deferred, restricted: false} ->
        {:ok,
         [
           %ErasureRestricted{
             subject_id: cmd.subject_id,
             purpose: cmd.purpose,
             restricted_on: cmd.restricted_on
           }
         ]}

      _ ->
        {:error, :nothing_to_restrict}
    end
  end
end
