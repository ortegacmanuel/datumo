defmodule Datumo.Erasure.ErasureRecord do
  @moduledoc """
  A person's erasure history (`args`: their id): every outcome, in order,
  with its dates and grounds. The evidence the controller keeps; it holds
  no personal data.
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
      |> Map.merge(Map.new(Map.delete(d, "subject_id"), fn {k, v} -> {String.to_atom(k), v} end))

    rows ++ [row]
  end

  defp outcome("ErasureRequested"), do: :requested
  defp outcome("ErasureDeferred"), do: :deferred
  defp outcome("ErasureExtended"), do: :extended
  defp outcome("ErasureRefused"), do: :refused
  defp outcome("ErasureCompleted"), do: :completed
  defp outcome("ErasureRestricted"), do: :restricted
end
