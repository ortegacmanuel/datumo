defmodule Datumo.Store.Fence do
  @moduledoc """
  Holds every write of a node for a moment, so a backup copies the store
  and the vault at one point (`Datumo.Backup`).

  Every write goes through `within/2`: an append (`Datumo.Store.append/3`)
  and every change to the vault (`Datumo.Vault`). `hold/2` closes the
  fence: new writes wait, writes already in flight finish, then the
  function runs with nothing being written, and the fence opens again.

  Re-entrant: a write inside a write (the personal layer appending to its
  inner store between a vault put and its commit) passes, so the whole
  outer write counts as one and is never cut in half.

  A write that waits longer than `:wait` (30 s by default) gives up with
  `{:error, :retry}`, which `Datumo.Decide` already repeats.

  Before `init/0` (called by `Datumo.App`) there is no fence, and writes
  pass: scripts, tests, the store copy.
  """

  @in_flight 1
  @closed 2
  @wait 30_000
  @step 5

  @doc "Creates the node's fence, once. Idempotent."
  def init do
    case :persistent_term.get(__MODULE__, nil) do
      nil -> :persistent_term.put(__MODULE__, :atomics.new(2, signed: true))
      _ -> :ok
    end
  end

  @doc """
  Runs `fun`, a write, unless the fence is held: then waits for it to open,
  up to `wait` ms, and gives up with `{:error, :retry}`.
  """
  def within(fun, wait \\ @wait) do
    case {ref(), Process.get(__MODULE__, 0)} do
      {nil, _} ->
        fun.()

      {_ref, depth} when depth > 0 ->
        Process.put(__MODULE__, depth + 1)

        try do
          fun.()
        after
          Process.put(__MODULE__, depth)
        end

      {ref, 0} ->
        case enter(ref, System.monotonic_time(:millisecond) + wait) do
          :ok ->
            Process.put(__MODULE__, 1)

            try do
              fun.()
            after
              Process.delete(__MODULE__)
              :atomics.sub(ref, @in_flight, 1)
            end

          :timeout ->
            {:error, :retry}
        end
    end
  end

  # Count in first, then look: a holder closes first, then waits for the
  # count to reach zero, so one of the two always sees the other.
  defp enter(ref, deadline) do
    :atomics.add(ref, @in_flight, 1)

    if :atomics.get(ref, @closed) == 0 do
      :ok
    else
      :atomics.sub(ref, @in_flight, 1)

      if System.monotonic_time(:millisecond) >= deadline do
        :timeout
      else
        Process.sleep(@step)
        enter(ref, deadline)
      end
    end
  end

  @doc """
  Closes the fence, waits for the writes in flight (up to `wait` ms), runs
  `fun` and opens it again, whatever `fun` does. `{:ok, result}`;
  `{:error, :busy}` when another hold is on, or the writes in flight didn't
  finish in time. Not from inside a write.
  """
  def hold(fun, wait \\ @wait) do
    ref = ref() || (init() && ref())

    if Process.get(__MODULE__, 0) > 0, do: raise(ArgumentError, "hold/2 inside a write")

    case :atomics.compare_exchange(ref, @closed, 0, 1) do
      :ok ->
        try do
          if drained?(ref, System.monotonic_time(:millisecond) + wait),
            do: {:ok, fun.()},
            else: {:error, :busy}
        after
          :atomics.put(ref, @closed, 0)
        end

      _held ->
        {:error, :busy}
    end
  end

  @doc "Whether the fence is held now."
  def held? do
    case ref() do
      nil -> false
      ref -> :atomics.get(ref, @closed) == 1
    end
  end

  defp drained?(ref, deadline) do
    cond do
      :atomics.get(ref, @in_flight) == 0 ->
        true

      System.monotonic_time(:millisecond) >= deadline ->
        false

      true ->
        Process.sleep(@step)
        drained?(ref, deadline)
    end
  end

  defp ref, do: :persistent_term.get(__MODULE__, nil)
end
