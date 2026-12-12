defmodule Datumo.Ledger.Memory do
  @moduledoc "A `Datumo.Ledger` in a process: for tests. Gone when it stops."
  @behaviour Datumo.Ledger
  use Agent

  @impl Datumo.Ledger
  def start_link(opts \\ []), do: Agent.start_link(fn -> [] end, Keyword.take(opts, [:name]))

  @impl Datumo.Ledger
  def append(pid, entry), do: Agent.update(pid, &[entry | &1])

  @impl Datumo.Ledger
  def entries(pid), do: pid |> Agent.get(& &1) |> Enum.reverse()
end
