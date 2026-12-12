defmodule Datumo.Ledger.Files do
  @moduledoc """
  A `Datumo.Ledger` in one file of JSON lines (`path:`), appended and
  synced to disk before `append/2` returns. A line cut short by a crash is
  skipped when read.
  """
  @behaviour Datumo.Ledger
  use GenServer

  @impl Datumo.Ledger
  def start_link(opts), do: GenServer.start_link(__MODULE__, Keyword.fetch!(opts, :path))

  @impl Datumo.Ledger
  def append(pid, entry), do: GenServer.call(pid, {:append, entry})

  @impl Datumo.Ledger
  def entries(pid), do: GenServer.call(pid, :entries)

  @impl GenServer
  def init(path) do
    File.mkdir_p!(Path.dirname(path))
    {:ok, io} = :file.open(path, [:append, :raw, :binary])

    # A line cut short by a crash is ended, so the next entry starts clean.
    case File.read(path) do
      {:ok, text} when text != "" ->
        unless String.ends_with?(text, "\n"), do: :ok = :file.write(io, "\n")

      _ ->
        :ok
    end

    {:ok, %{path: path, io: io}}
  end

  @impl GenServer
  def handle_call({:append, entry}, _from, %{io: io} = state) do
    :ok = :file.write(io, [Jason.encode!(entry), ?\n])
    :ok = :file.datasync(io)
    {:reply, :ok, state}
  end

  def handle_call(:entries, _from, %{path: path} = state) do
    entries =
      path
      |> File.stream!()
      |> Enum.flat_map(fn line ->
        case Jason.decode(line) do
          {:ok, %{} = entry} -> [entry]
          _ -> []
        end
      end)

    {:reply, entries, state}
  end

  @impl GenServer
  def terminate(_reason, %{io: io}), do: :file.close(io)
end
