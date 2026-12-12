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
      the task crashes) is **tried again later, each time later**: after one
      sweep, then two, four… up to `:max_backoff`. Its failure is **logged
      once** until it changes or the row succeeds.
    * After `:max_attempts` failures in a row the processor **gives up** on it:
      the row is **parked**, logged as an error, and not tried again until
      `retry/2` or a restart. `parked/1` lists the parked rows. A parked row
      stays in the to-do view, which is the durable queue: nothing is lost.
    * When a row ends, well or not, the next rows start at once.

  ## What every row of a pass shares

  A processor that needs the same costly input for every row (a whole view
  to compare each row against, say) defines `pass/0` and `work/2` instead of
  `work/1`. Datumo calls `pass/0` when it starts rows and has no value at
  hand, and hands that value to `work(row, pass)` for every row it starts
  while it is busy. The value is dropped when nothing is in flight any more,
  and at every sweep: a long queue is worked with one value, never older
  than a sweep. `run_once/2` calls `pass/0` once.

      def pass, do: Registry.all()

      def work(plot, others), do: …

  ## When a row can't be done

  Parking is for what nobody expected: a file that isn't there, a service
  that keeps refusing. It lives in the processor's memory and in the log, not
  in the store: Datumo writes only the model's events. When a failure is
  something the business must see and act on, it isn't a failure: put it on
  the board as a fact, and let the decider write it (a `GeometryIrreparable`
  next to `GeometryNormalised`). That fact takes the row out of the to-do
  view, as any outcome does.

  `work/1` may be called again for a row whose command was already decided
  (a crash between the effect and the append, a view that is slow to drop
  the row): the decider must refuse the repeat, as `SendReminder` refuses a
  second reminder. The effect should be safe to repeat, or check first.

  ## Options

  From `use Datumo.Processor, …`, overridden by `Datumo.App`'s per-slice
  config: `:max_in_flight`, `:sweep` (ms), `:max_attempts` (default 10;
  `:infinity` never gives up), `:max_backoff` (ms, default one hour),
  `:start?` (`false` starts nothing: tests call `run_once/2` instead).
  """

  use GenServer

  require Logger

  alias Datumo.Model
  alias Datumo.Model.Slice

  @doc "The effect for one row of the to-do view, and the command it leads to."
  @callback work(row :: term()) :: {:ok, struct()} | {:error, term()}

  @doc "`work/1`, with the value `pass/0` gave for this pass."
  @callback work(row :: term(), pass :: term()) :: {:ok, struct()} | {:error, term()}

  @doc "What every row shares while the processor is busy. With `work/2`."
  @callback pass() :: term()

  @doc "The to-do view's arguments, read on every pass. Default: `nil`."
  @callback todo_args() :: term()

  @doc "What tells one row from another. Default: the row."
  @callback key(row :: term()) :: term()

  @optional_callbacks todo_args: 0, key: 1, pass: 0, work: 1, work: 2

  @defaults [
    max_in_flight: 1,
    sweep: :timer.minutes(1),
    max_attempts: 10,
    max_backoff: :timer.hours(1),
    start?: true
  ]

  # Events arrive in bursts (one decision appends several); one pass for all.
  @debounce_ms 20

  defmacro __using__(opts) do
    quote do
      @behaviour Datumo.Processor
      @before_compile Datumo.Processor

      @doc false
      def __datumo_processor__, do: unquote(opts)
    end
  end

  defmacro __before_compile__(env) do
    work1? = Module.defines?(env.module, {:work, 1}, :def)
    work2? = Module.defines?(env.module, {:work, 2}, :def)
    pass? = Module.defines?(env.module, {:pass, 0}, :def)

    problem =
      cond do
        work1? and work2? -> "defines both work/1 and work/2: one or the other"
        not work1? and not work2? -> "needs work/1 (or pass/0 and work/2)"
        work2? and not pass? -> "defines work/2 but not pass/0, which gives its second argument"
        pass? and not work2? -> "defines pass/0, but only work/2 receives it"
        true -> nil
      end

    if problem do
      raise CompileError,
        file: env.file,
        line: env.line,
        description: "#{inspect(env.module)} (Datumo.Processor) #{problem}"
    end
  end

  @doc """
  What a processor needs from the model for one automation slice: the slice's
  processor and decider, the to-do view's read model and the event types it
  reads, and the model itself (`init/1` checks the slice isn't retired).
  `nil` when the slice can't run here: it's retired, its processor doesn't
  use `Datumo.Processor`, or its `todo` is `:none`.
  """
  def automation(%Model{}, %Slice{type: :automation, status: :retired}), do: nil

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
        reads_purposes: view.reads_purposes,
        reads: view.reads,
        model: model
      }
    end
  end

  @doc "Whether `module` uses `Datumo.Processor`."
  def processor?(module) do
    Code.ensure_loaded?(module) and Datumo.Exported.exported?(module, :__datumo_processor__, 0)
  end

  @doc """
  One synchronous pass over the to-do view, one row after another, with no
  limits and no retries: `[{key, :ok | {:error, reason}}]`. For tests.
  """
  def run_once(automation, store) do
    store = resolve_store(store)

    case rows(automation, store) do
      [] ->
        []

      rows ->
        shared = shared(automation)
        for row <- rows, do: {key(automation, row), work(automation, store, row, shared)}
    end
  end

  @doc """
  The rows `processor` gave up on: `[%{key: key, reason: reason, attempts: n}]`.
  `processor` is the slice's processor module (the process's name).
  """
  def parked(processor), do: GenServer.call(processor, :parked)

  @doc """
  Tries the row `key` again now, from its first attempt: a parked row, or one
  waiting for its next try. `:ok` whether or not it had failed.
  """
  def retry(processor, key), do: GenServer.call(processor, {:retry, key})

  @doc """
  How `processor` is doing, from its last pass (it reads nothing to answer):
  `%{todo: n | nil, in_flight: n, waiting: n, parked: [...], last_pass_at:
  %DateTime{} | nil}`. `todo` is the rows its to-do view had then (`nil`
  before its first pass); `waiting`, the failed rows waiting to be tried
  again; `parked`, as `parked/1`.
  """
  def status(processor, timeout \\ 5_000), do: GenServer.call(processor, :status, timeout)

  ## The process

  def child_spec(opts) do
    automation = Keyword.fetch!(opts, :automation)
    %{id: {__MODULE__, automation.name}, start: {__MODULE__, :start_link, [opts]}}
  end

  @doc """
  Starts the processor of `:automation` (from `automation/2`) on `:store` (a
  store, or a function that returns one, called once at start). Other options
  override the slice's.

  It refuses to start, wherever it's started from, when the automation
  doesn't carry its model (build it with `automation/2`), or when that model
  retired the slice (`status :retired`): `{:error, {:retired_slice, name}}`.
  """
  def start_link(opts) do
    automation = Keyword.fetch!(opts, :automation)
    GenServer.start_link(__MODULE__, opts, name: automation.processor)
  end

  @impl true
  def init(opts) do
    automation = Keyword.fetch!(opts, :automation)

    case retired(automation) do
      nil -> start(automation, opts)
      reason -> {:stop, reason}
    end
  end

  defp retired(%{model: %Model{} = model, name: name}) do
    if Enum.any?(Model.tombstones(model), fn {_, s} -> s.name == name end),
      do: {:retired_slice, name}
  end

  defp retired(%{name: name}), do: {:no_model, name}

  defp start(automation, opts) do
    settings =
      @defaults
      |> Keyword.merge(automation.processor.__datumo_processor__())
      |> Keyword.merge(Keyword.drop(opts, [:automation, :store]))

    state = %{
      automation: automation,
      store: Keyword.fetch!(opts, :store),
      max_in_flight: Keyword.fetch!(settings, :max_in_flight),
      sweep: Keyword.fetch!(settings, :sweep),
      max_attempts: Keyword.fetch!(settings, :max_attempts),
      max_backoff: Keyword.fetch!(settings, :max_backoff),
      tasks: nil,
      in_flight: %{},
      # key => %{reason, attempts, retry_at}: a monotonic time in ms, or :parked.
      failed: %{},
      pass?: false,
      # What `pass/0` gave, while the processor is busy: `{:ok, value}` or nil.
      shared: nil,
      # The last pass: how many rows its to-do view had, and when.
      last: nil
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
    {:noreply, pass(%{state | shared: nil})}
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

  @impl true
  def handle_call(:parked, _from, state) do
    parked =
      for {key, %{retry_at: :parked} = f} <- state.failed,
          do: %{key: key, reason: f.reason, attempts: f.attempts}

    {:reply, parked, state}
  end

  def handle_call(:status, _from, state) do
    {parked, waiting} = Enum.split_with(state.failed, fn {_, f} -> f.retry_at == :parked end)

    {:reply,
     %{
       todo: state.last && state.last.todo,
       last_pass_at: state.last && state.last.at,
       in_flight: map_size(state.in_flight),
       waiting: length(waiting),
       parked: for({key, f} <- parked, do: %{key: key, reason: f.reason, attempts: f.attempts})
     }, state}
  end

  def handle_call({:retry, key}, _from, state),
    do: {:reply, :ok, pass(%{state | failed: Map.delete(state.failed, key)})}

  # Tried again later, each time later; given up on after `:max_attempts`.
  # A failure is logged once until it changes; giving up, always.
  defp failed(state, key, reason) do
    previous = state.failed[key]
    attempts = if(previous, do: previous.attempts, else: 0) + 1
    name = state.automation.name

    retry_at =
      if state.max_attempts != :infinity and attempts >= state.max_attempts do
        Logger.error(
          "#{name}: gave up on the row #{inspect(key)} after #{attempts} attempts: " <>
            "#{inspect(reason)}. It stays in the to-do view; " <>
            "Datumo.Processor.retry/2 or a restart tries it again"
        )

        :parked
      else
        delay = backoff(state, attempts)

        if previous == nil or previous.reason != reason do
          Logger.error(
            "#{name}: the row #{inspect(key)} failed: #{inspect(reason)}; " <>
              "it is tried again in #{div(delay, 1000)} s"
          )
        end

        now() + delay
      end

    failure = %{reason: reason, attempts: attempts, retry_at: retry_at}
    %{state | failed: Map.put(state.failed, key, failure)}
  end

  # One sweep after the first failure, then twice as long each time.
  defp backoff(state, attempts) do
    doubled = state.sweep * Integer.pow(2, min(attempts - 1, 30))
    min(doubled, state.max_backoff)
  end

  defp ready?(nil, _now), do: true
  defp ready?(%{retry_at: :parked}, _now), do: false
  defp ready?(%{retry_at: at}, now), do: now >= at

  defp now, do: System.monotonic_time(:millisecond)

  defp pass(state) do
    rows = rows(state.automation, state.store)
    keys = rows |> Enum.map(&key(state.automation, &1)) |> MapSet.new()
    running = state.in_flight |> Map.values() |> MapSet.new()
    now = now()

    to_start =
      rows
      |> Enum.reject(fn row ->
        key = key(state.automation, row)
        MapSet.member?(running, key) or not ready?(state.failed[key], now)
      end)
      |> Enum.take(max(state.max_in_flight - map_size(state.in_flight), 0))

    # `pass/0` only when something starts and there is no value at hand: it
    # may be costly. The value lasts while the processor is busy.
    state =
      if to_start != [] and state.shared == nil,
        do: %{state | shared: {:ok, shared(state.automation)}},
        else: state

    shared = with {:ok, value} <- state.shared, do: value

    in_flight =
      Enum.reduce(to_start, state.in_flight, fn row, in_flight ->
        %{automation: automation, store: store} = state

        task =
          Task.Supervisor.async_nolink(state.tasks, fn ->
            work(automation, store, row, shared)
          end)

        Map.put(in_flight, task.ref, key(automation, row))
      end)

    # Rows that left the view leave the failure log too. Nothing in flight:
    # the busy spell is over, and so is its `pass/0` value.
    %{
      state
      | last: %{todo: length(rows), at: DateTime.utc_now()},
        in_flight: in_flight,
        failed: Map.take(state.failed, MapSet.to_list(keys)),
        shared: if(in_flight == %{}, do: nil, else: state.shared)
    }
  rescue
    e ->
      Logger.warning(
        "#{state.automation.name}: could not prepare its pass: #{Exception.message(e)}"
      )

      state
  end

  ## A row

  defp rows(automation, store) do
    processor = automation.processor

    args =
      if Datumo.Exported.exported?(processor, :todo_args, 0), do: processor.todo_args(), else: nil

    store
    |> Datumo.Store.Personal.for_purposes(Map.get(automation, :reads_purposes, []))
    |> Datumo.StateView.read(automation.read_model, args)
    |> List.wrap()
  end

  defp key(automation, row) do
    if Datumo.Exported.exported?(automation.processor, :key, 1),
      do: automation.processor.key(row),
      else: row
  end

  # What every row of this pass shares; `nil` without `pass/0`.
  defp shared(automation) do
    if Datumo.Exported.exported?(automation.processor, :pass, 0),
      do: automation.processor.pass(),
      else: nil
  end

  defp work(automation, store, row, shared) do
    processor = automation.processor

    result =
      if Datumo.Exported.exported?(processor, :work, 2),
        do: processor.work(row, shared),
        else: processor.work(row)

    with {:ok, command} <- result,
         {:ok, _events} <-
           Datumo.Decide.execute(store, automation.decider, command,
             metadata: %{"actor" => "system", "slice" => automation.name}
           ) do
      :ok
    else
      {:error, reason} -> {:error, reason}
      other -> {:error, {:unexpected, other}}
    end
  end

  defp resolve_store(store) when is_function(store, 0), do: store.()
  defp resolve_store(store), do: store
end
