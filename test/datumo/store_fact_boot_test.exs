defmodule Datumo.Store.FactBootTest do
  # Registers names in FACT's global registry: not async.
  use ExUnit.Case, async: false

  # FACT registers a database's registry name a moment before the registry's
  # table exists; a lookup in between raises. Waiting for the database must
  # take that as "not yet", not crash (seen at NAMU's boot, 2026-12-13).
  test "a registry without its table yet is not ready, not a crash" do
    {:ok, _} = Application.ensure_all_started(:fact)
    id = "BOOTRACE#{System.unique_integer([:positive])}"
    name = "boot_race_#{System.unique_integer([:positive])}"

    test_pid = self()

    holder =
      spawn(fn ->
        {:ok, _} = Registry.register(Fact.Registry, {:id, name}, id)
        Process.register(self(), Fact.Registry.registry(id))
        send(test_pid, :ready)
        Process.sleep(:infinity)
      end)

    assert_receive :ready

    assert_raise RuntimeError, ~r/did not start in time/, fn ->
      Datumo.Store.Fact.database_id!(name, 2)
    end

    Process.exit(holder, :kill)
  end
end
