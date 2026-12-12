defmodule Datumo.Erasure.ExtendErasureDeadline.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Erasure.Events.ErasureExtended
  alias Datumo.Erasure.{ExtendErasureDeadline, Rules, SubjectEvents}

  @impl true
  def query(%ExtendErasureDeadline{subject_id: id}), do: SubjectEvents.query(id)
  @impl true
  def initial_state, do: SubjectEvents.initial()
  @impl true
  def apply_event(open, record), do: SubjectEvents.apply(open, record)

  @impl true
  def execute(%ExtendErasureDeadline{} = cmd, open) do
    pending = for {_p, %{kind: :requested} = o} <- open, do: o

    cond do
      pending == [] ->
        {:error, :nothing_pending}

      Enum.any?(
        pending,
        &(Date.compare(cmd.due_on, Rules.plus(&1.received_on, [3, "months"])) == :gt)
      ) ->
        {:error, :beyond_three_months}

      Enum.all?(pending, &(Date.compare(cmd.due_on, &1.due_on) != :gt)) ->
        {:error, :not_later}

      true ->
        {:ok,
         [%ErasureExtended{subject_id: cmd.subject_id, due_on: cmd.due_on, reason: cmd.reason}]}
    end
  end
end
