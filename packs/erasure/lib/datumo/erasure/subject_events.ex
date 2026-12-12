defmodule Datumo.Erasure.SubjectEvents do
  @moduledoc false
  # The pack's events of one person, and what's open for them: the shared
  # fold of the deciders that act on a person's requests.

  import Datumo.Query

  @types ~w(datumo.erasure.ErasureRequested datumo.erasure.ErasureDeferred
            datumo.erasure.ErasureExtended datumo.erasure.ErasureRefused
            datumo.erasure.ErasureCompleted datumo.erasure.ErasureRestricted)

  def query(subject_id), do: types(@types) |> tags(["datumo.erasure.subject:#{subject_id}"])

  # %{purpose => %{kind:, received_on:, due_on:, until:}}, the open ones.
  def initial, do: %{}

  def apply(open, %{"event_type" => "datumo.erasure.ErasureRequested", "event_data" => d}),
    do:
      Map.put(open, d["purpose"], %{
        kind: :requested,
        received_on: date(d["received_on"]),
        due_on: date(d["due_on"])
      })

  def apply(open, %{"event_type" => "datumo.erasure.ErasureDeferred", "event_data" => d}),
    do:
      Map.put(open, d["purpose"], %{
        kind: :deferred,
        received_on: date(d["received_on"]),
        until: date(d["until"]),
        due_on: nil,
        restricted: false
      })

  def apply(open, %{"event_type" => "datumo.erasure.ErasureRestricted", "event_data" => d}) do
    case Map.fetch(open, d["purpose"]) do
      {:ok, o} -> Map.put(open, d["purpose"], Map.put(o, :restricted, true))
      :error -> open
    end
  end

  def apply(open, %{"event_type" => "datumo.erasure.ErasureExtended", "event_data" => d}),
    do:
      Map.new(open, fn
        {p, %{kind: :requested} = o} -> {p, %{o | due_on: date(d["due_on"])}}
        other -> other
      end)

  def apply(open, %{"event_type" => type, "event_data" => %{"purpose" => p}})
      when type in ~w(datumo.erasure.ErasureRefused datumo.erasure.ErasureCompleted),
      do: Map.delete(open, p)

  def apply(open, _record), do: open

  def date(value), do: Datumo.Erasure.Rules.date(value)
end
