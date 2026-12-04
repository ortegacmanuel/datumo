defmodule Datumo.Processor do
  @moduledoc """
  The runtime of an automation slice: it works the rows of the automation's
  to-do view, one command per row. The slice writes only `work/1`; this module
  does the waking, the reading, the limits and the retries.

      defmodule Library.Slices.SendReminder.Processor do
        use Datumo.Processor, max_in_flight: 1

        alias Library.Slices.SendReminder.SendReminder

        # The to-do view's arguments, read on every pass.
        @impl true
        def todo_args, do: Date.utc_today()

        # The effect at the edge, then the command. Datumo decides it with the
        # decider the model names, and writes the events.
        @impl true
        def work(loan) do
          with :ok <- Mailer.remind(loan) do
            SendReminder.new(loan, %{sent_at: DateTime.utc_now()})
          end
        end
      end

  `Datumo.App` starts one per automation of the model whose `processor` uses
  this module. The model says the rest: the to-do view (`todo`), the events
  that view reads, the decider.

  ## How it runs

    * **Wakes** when an event the to-do view reads is appended
      (`Datumo.Store.subscribe/2`), and on a slow **sweep** (`:sweep`, default
      one minute) in case a wake-up was missed or a row became due with time.
    * **Reads** the rows through `Datumo.StateView.read/3`, with `todo_args/0`
      (`nil` if the slice doesn't define it).
    * **Starts** up to `:max_in_flight` rows at once (default 1), each in a
      task, and never the same row twice at the same time. A row is told apart
      by `key/1` (the row itself if the slice doesn't define it).
    * A row that fails (`work/1` or the decider returns `{:error, reason}`, or
      the task crashes) waits for the next sweep, and its failure is **logged
      once** until it changes or the row succeeds. The row stays in the to-do
      view, which is the durable queue: nothing is lost on a restart.
    * When a row ends, well or not, the next rows start at once.

  `work/1` may be called again for a row whose command was already decided
  (a crash between the effect and the append, a view that is slow to drop
  the row): the decider must refuse the repeat, as `SendReminder` refuses a
  second reminder. The effect should be safe to repeat, or check first.

  ## Options

  From `use Datumo.Processor, …`, overridden by `Datumo.App`'s per-slice
  config: `:max_in_flight`, `:sweep` (ms), `:start?` (`false` starts nothing:
  tests call `run_once/2` instead).
  """

  use GenServer

  require Logger

  alias Datumo.Model
  alias Datumo.Model.Slice

  @doc "The effect for one row of the to-do view, and the command it leads to."
  @callback work(row :: term()) :: {:ok, struct()} | {:error, term()}

  @doc "The to-do view's arguments, read on every pass. Default: `nil`."
  @callback todo_args() :: term()

  @doc "What tells one row from another. Default: the row."
  @callback key(row :: term()) :: term()

  @optional_callbacks todo_args: 0, key: 1

  @defaults [max_in_flight: 1, sweep: :timer.minutes(1), start?: true]

  # Events arrive in bursts (one decision appends several); one pass for all.
  @debounce_ms 20

  defmacro __using__(opts) do
    quote do
      @behaviour Datumo.Processor

      @doc false
      def __datumo_processor__, do: unquote(opts)
    end
  end

  @doc """
  What a processor needs from the model for one automation slice: the slice's
  processor and decider, the to-do view's read model and the event types it
  reads. `nil` when the slice can't run here: its processor doesn't use
  `Datumo.Processor`, or its `todo` is `:none`.
  """
  def automation(%Model{} = model, %Slice{type: :automation} = slice) do
    view =
      Enum.find_value(Model.slices(model), fn
        {_, %Slice{type: :state_view, read_model: %{name: name}} = v} when name == slice.todo -> v
        _ -> nil
      end)

    processor = slice.processor && slice.processor.module

    if view && processor && processor?(processor) do
      %{
        name: slice.name,
        processor: processor,
        decider: slice.decider,
        read_model: view.read_model.module,
        reads: view.reads
      }
    end
  end

  @doc "Whether `module` uses `Datumo.Processor`."
  def processor?(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :__datumo_processor__, 0)
  end

  @doc """
  One synchronous pass over the to-do view, one row after another, with no
  limits and no retries: `[{key, :ok | {:error, reason}}]`. For tests.
  """
  def run_once(automation, store) do
    store = resolve_store(store)

    for row <- rows(automation, store),
        do: {key(automation, row), work(automation, store, row)}
  end

  ## The process

  def child_spec(opts) do
    automation = Keyword.fetch!(opts, :automation)
    %{id: {__MODULE__, automation.name}, start: {__MODULE__, :start_link, [opts]}}
  end

  @doc """
  Starts the processor of `:automation` (from `automation/2`) on `:store` (a
  store, or a function that returns one, called once at start). Other options
  override the slice's.
  """
  def start_link(opts) do
    automation = Keyword.fetch!(opts, :automation)
    GenServer.start_link(__MODULE__, opts, name: automation.processor)
  end

  @impl true
  def init(opts) do
    automation = Keyword.fetch!(opts, :automation)

    settings =
      @defaults
      |> Keyword.merge(automation.processor.__datumo_processor__())
      |> Keyword.merge(Keyword.drop(opts, [:automation, :store]))

    state = %{
      automation: automation,
      store: Keyword.fetch!(opts, :store),
      max_in_flight: Keyword.fetch!(settings, :max_in_flight),
      sweep: Keyword.fetch!(settings, :sweep),
      tasks: nil,
      in_flight: %{},
      waiting: MapSet.new(),
      failed: %{},
      pass?: false
    }

    if Keyword.fetch!(settings, :start?),
      do: {:ok, state, {:continue, :start}},
      else: {:ok, state}
  end

  @impl true
  def handle_continue(:start, state) do
    store = resolve_store(state.store)
    {:ok, tasks} = Task.Supervisor.start_link()
    :ok = Datumo.Store.subscribe(store, Datumo.Query.types(state.automation.reads))
    Process.send_after(self(), :sweep, state.sweep)
    {:noreply, pass(%{state | store: store, tasks: tasks})}
  end

  @impl true
  def handle_info({:datumo_event, _record}, %{pass?: true} = state), do: {:noreply, state}

  def handle_info({:datumo_event, _record}, state) do
    Process.send_after(self(), :pass, @debounce_ms)
    {:noreply, %{state | pass?: true}}
  end

  def handle_info(:pass, state), do: {:noreply, pass(%{state | pass?: false})}

  def handle_info(:sweep, state) do
    Process.send_after(self(), :sweep, state.sweep)
    {:noreply, pass(%{state | waiting: MapSet.new()})}
  end

  def handle_info({ref, result}, state) when is_reference(ref) do
    Process.demonitor(ref, [:flush])
    {key, in_flight} = Map.pop(state.in_flight, ref)
    state = %{state | in_flight: in_flight}

    case result do
      :ok -> {:noreply, pass(%{state | failed: Map.delete(state.failed, key)})}
      {:error, reason} -> {:noreply, state |> failed(key, reason) |> pass()}
    end
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, state) do
    {key, in_flight} = Map.pop(state.in_flight, ref)
    {:noreply, %{state | in_flight: in_flight} |> failed(key, {:crash, reason}) |> pass()}
  end

  def handle_info(_other, state), do: {:noreply, state}

  # The row waits for the next sweep; its failure is logged once.
  defp failed(state, key, reason) do
    if state.failed[key] != reason do
      Logger.error(
        "#{state.automation.name}: the row #{inspect(key)} failed: #{inspect(reason)}; " <>
          "it waits for the next sweep"
      )
    end

    %{state | waiting: MapSet.put(state.waiting, key), failed: Map.put(state.failed, key, reason)}
  end

  defp pass(state) do
    rows = rows(state.automation, state.store)
    keys = rows |> Enum.map(&key(state.automation, &1)) |> MapSet.new()
    running = state.in_flight |> Map.values() |> MapSet.new()

    in_flight =
      rows
      |> Enum.reject(fn row ->
        key = key(state.automation, row)
        MapSet.member?(running, key) or MapSet.member?(state.waiting, key)
      end)
      |> Enum.take(max(state.max_in_flight - map_size(state.in_flight), 0))
      |> Enum.reduce(state.in_flight, fn row, in_flight ->
        %{automation: automation, store: store} = state

        task =
          Task.Supervisor.async_nolink(state.tasks, fn -> work(automation, store, row) end)

        Map.put(in_flight, task.ref, key(automation, row))
      end)

    # Rows that left the view leave the failure log too.
    %{state | in_flight: in_flight, failed: Map.take(state.failed, MapSet.to_list(keys))}
  rescue
    e ->
      Logger.warning(
        "#{state.automation.name}: could not read its to-do list: #{Exception.message(e)}"
      )

      state
  end

  ## A row

  defp rows(automation, store) do
    processor = automation.processor

    args =
      if function_exported?(processor, :todo_args, 0), do: processor.todo_args(), else: nil

    store |> Datumo.StateView.read(automation.read_model, args) |> List.wrap()
  end

  defp key(automation, row) do
    if function_exported?(automation.processor, :key, 1),
      do: automation.processor.key(row),
      else: row
  end

  defp work(automation, store, row) do
    with {:ok, command} <- automation.processor.work(row),
         {:ok, _events} <- Datumo.Decide.execute(store, automation.decider, command) do
      :ok
    else
      {:error, reason} -> {:error, reason}
      other -> {:error, {:unexpected, other}}
    end
  end

  defp resolve_store(store) when is_function(store, 0), do: store.()
  defp resolve_store(store), do: store
end
