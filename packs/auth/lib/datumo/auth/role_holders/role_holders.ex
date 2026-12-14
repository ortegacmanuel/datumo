defmodule Datumo.Auth.RoleHolders do
  @moduledoc """
  The accounts that have a role (args `%{role: "admin"}`): their ids,
  sorted. "Is there an admin yet?" (`Datumo.Auth.invite_admin/3`).
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  @impl true
  def args(%{"role" => role}), do: %{role: role}
  def args(_params), do: nil

  @impl true
  def query(_args), do: types(~w(datumo.auth.RoleGranted datumo.auth.RoleRevoked))

  @impl true
  def initial_state, do: %{}

  @impl true
  def apply_event(s, %{"event_type" => "datumo.auth.RoleGranted", "event_data" => d}),
    do: Map.update(s, d["role"], MapSet.new([d["account_id"]]), &MapSet.put(&1, d["account_id"]))

  def apply_event(s, %{"event_type" => "datumo.auth.RoleRevoked", "event_data" => d}),
    do: Map.update(s, d["role"], MapSet.new(), &MapSet.delete(&1, d["account_id"]))

  @impl true
  def project(s, %{role: role}), do: s |> Map.get(to_string(role), MapSet.new()) |> Enum.sort()
end
