defmodule Datumo.Erasure.ErasureRecord do
  @moduledoc """
  A person's erasure history (`args`: their id): every outcome, in order,
  with its dates and grounds. The evidence the controller keeps; it holds
  no personal data.

  Whoever may ask for the person's erasure (the app's `may_request?/2`)
  may read it; anyone else reads `nil` (`visible?/2`, since 0.2.1), so the
  view can be served to people for their own record.
  """
  @behaviour Datumo.StateView

  alias Datumo.Erasure.SubjectEvents

  @impl true
  def args(%{"subject_id" => id}), do: id
  def args(_params), do: nil

  @impl true
  def query(id), do: SubjectEvents.query(id)

  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(rows, %{"event_type" => "datumo.erasure." <> outcome, "event_data" => d}) do
    row =
      %{outcome: outcome(outcome)}
      |> Map.merge(Map.new(d, fn {k, v} -> {String.to_atom(k), v} end))

    rows ++ [row]
  end

  # The rows all name one person: the requester sees them if they may ask
  # for that person's erasure. No rows reveal nothing.
  @impl true
  def visible?([], _actor), do: true

  def visible?([%{subject_id: id} | _], actor),
    do:
      Datumo.Pack.hook(Datumo.Erasure, :may_request?, [
        Datumo.Pack.audit(Datumo.Erasure, actor),
        id
      ]) == true

  defp outcome("ErasureRequested"), do: :requested
  defp outcome("ErasureDeferred"), do: :deferred
  defp outcome("ErasureExtended"), do: :extended
  defp outcome("ErasureRefused"), do: :refused
  defp outcome("ErasureCompleted"), do: :completed
  defp outcome("ErasureRestricted"), do: :restricted
end
