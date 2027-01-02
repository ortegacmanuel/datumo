defmodule Datumo.Inspector do
  @moduledoc """
  What a running app holds, for `mix datumo.ide --node`: how many events of
  each type the model names are in the store, and how each automation is
  doing (rows on its to-do list, rows it gave up on). Also the last events of
  a type, and a state view read now (`view/3`), to look at.

  It runs **on the app's node** (the IDE calls it over distribution, with
  `:erpc`) and it only reads: it never appends, never retries a row, never
  starts or stops a process. Counting uses the store's type index where the
  store has one (FACT), without reading the events. Of the app's code it
  runs only a view's read model, when asked to read that view (a pure
  fold); an automation's numbers are what its running processor saw on
  its last pass (`Datumo.Processor.status/2`), not a fresh read of its to-do
  view (whose `todo_args/0` may be costly, or reach out).

  Everything it returns is plain data (string keys, JSON-ready), so an IDE
  of another Datumo version can read it; `version/0` says which shape.
  """

  alias Datumo.Model.Slice

  @version 1

  @doc "The shape of what this module returns. The IDE checks it before asking."
  def version, do: @version

  @doc """
  The app's state, by the model `module` names (the module that `use`s
  `Datumo.Model`):

      %{"version" => 1, "node" => "app@host", "at" => "2026-12-08T…Z",
        "datumo" => "0.7.21",
        "events" => %{"LoanStarted" => 12, …},
        "automations" => %{"Send reminder" =>
           %{"running" => true, "managed" => true, "todo" => 3, "in_flight" => 1,
             "waiting" => 0, "last_pass_at" => "…",
             "parked" => [%{"key" => …, "reason" => …, "attempts" => 5}]}}}

  An automation whose processor isn't running is `%{"running" => false,
  "managed" => true}`; one the app runs itself (not with
  `Datumo.Processor`), `%{"running" => false, "managed" => false}`; one in
  the middle of a long pass, `%{"running" => true, "managed" => true,
  "busy" => true}` (it isn't waited for).

  A part that fails to read is `%{"error" => message}` in its place; the
  rest still comes.
  """
  def snapshot(module) do
    model = module.__datumo_model__()
    store = store(module)

    %{
      "version" => @version,
      "node" => Atom.to_string(node()),
      "at" => DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601(),
      "datumo" => to_string(Application.spec(:datumo, :vsn) || ""),
      "events" => Map.new(event_types(model), &{&1, safely(fn -> count(store, &1) end)}),
      "automations" => automations(model)
    }
  end

  @doc """
  The last `limit` events of `type` (newest first), as the store gives them:
  `"event_type"`, `"event_data"`, `"event_tags"`, `"event_metadata"`,
  `"store_position"`, `"event_id"`. `type` must be one the model names.
  """
  def events(module, type, limit \\ 20) when is_binary(type) and is_integer(limit) do
    model = module.__datumo_model__()

    if type in event_types(model),
      do: module |> store() |> last(type, min(limit, 200)),
      else: {:error, :unknown_type}
  end

  @doc """
  Reads the state view `name` now, as the app would serve it, and returns
  it printed: `%{"view", "args", "ms", "result"}`, or `{:error, message}`.

  `raw` gives its arguments: query params (`lot_id=l1&page=2`) when the read
  model has `args/1` (as `Datumo.Web` reads them); otherwise empty for
  `nil`, `key=value&…` for a map (keys the code already knows), anything
  else for that string (an id). It reads as `:system`, so the actor's
  `scope/1` and `visible?/2` don't apply: the operator sees every row.

  It runs the view's read model, a fold over its events (Datumo's rules keep
  read models pure: no store, no clock), and nothing else of the app's.
  """
  def view(module, name, raw \\ "") when is_binary(name) and is_binary(raw) do
    model = module.__datumo_model__()

    slice =
      Enum.find_value(Datumo.Model.slices(model), fn
        {_, %Slice{type: :state_view, name: ^name} = s} -> s
        _ -> nil
      end)

    with %Slice{} <- slice || {:error, "the model has no view #{name}"},
         read_model = slice.read_model.module,
         {:ok, args} <- view_args(read_model, String.trim(raw)) do
      args = Datumo.StateView.with_generated(read_model, args, :system)
      store = Datumo.Store.Personal.for_purposes(store(module), slice.reads_purposes)
      {us, view} = :timer.tc(fn -> Datumo.StateView.read(store, read_model, args) end)

      %{
        "view" => name,
        "args" => inspect(args),
        "ms" => div(us, 1000),
        "result" => inspect(view, pretty: true, width: 80, limit: 1_000, printable_limit: 4_096)
      }
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp view_args(read_model, raw) do
    cond do
      Datumo.Exported.exported?(read_model, :args, 1) and raw != "" and
          not String.contains?(raw, "=") ->
        {:error,
         "this view reads its arguments as query params (its args/1): " <>
           "write key=value&key=value, as its web route takes them"}

      Datumo.Exported.exported?(read_model, :args, 1) ->
        {:ok, read_model.args(URI.decode_query(raw))}

      raw == "" ->
        {:ok, nil}

      # As its web route hands them over: string keys and values.
      String.contains?(raw, "=") ->
        {:ok, URI.decode_query(raw)}

      true ->
        {:ok, raw}
    end
  end

  @doc "The event types the model names (produced, read, or produced elsewhere)."
  def event_types(%Datumo.Model{} = model) do
    named =
      for {_chapter, slice} <- Datumo.Model.slices(model),
          %{name: name} <- slice.produces ++ slice.reads,
          do: name

    contract = for {_, e} <- Datumo.Model.contract_events(model), do: e.name
    Enum.uniq(named ++ model.produced_elsewhere ++ contract) |> Enum.sort()
  end

  # Asked all at once: a processor in the middle of a long pass answers when
  # it's done, so it's reported busy rather than waited for.
  @busy_after 1_000

  defp automations(model) do
    slices = for {_c, %Slice{type: :automation} = s} <- Datumo.Model.slices(model), do: s

    slices
    |> Task.async_stream(fn s -> safely(fn -> automation(model, s) end) end,
      timeout: @busy_after * 3,
      on_timeout: :kill_task,
      ordered: true
    )
    |> Enum.zip(slices)
    |> Map.new(fn
      {{:ok, status}, s} -> {s.name, status}
      {{:exit, _}, s} -> {s.name, %{"error" => "didn't answer"}}
    end)
  end

  # What the running processor saw on its last pass: the inspector runs none
  # of the app's code (a `todo_args/0` may download or scan), it only asks.
  defp automation(model, slice) do
    case Datumo.Processor.automation(model, slice) do
      nil ->
        %{"running" => false, "managed" => false}

      a ->
        if Process.whereis(a.processor) do
          status(a)
        else
          %{"running" => false, "managed" => true}
        end
    end
  end

  defp status(a) do
    case catch_exit(fn -> Datumo.Processor.status(a.processor, @busy_after) end) do
      {:exit, {:timeout, _}} ->
        %{"running" => true, "managed" => true, "busy" => true}

      {:exit, reason} ->
        %{"running" => false, "managed" => true, "error" => "exit: " <> inspect(reason)}

      {:ok, s} ->
        %{
          "running" => true,
          "managed" => true,
          "todo" => s.todo,
          "in_flight" => s.in_flight,
          "waiting" => s.waiting,
          "last_pass_at" => s.last_pass_at && DateTime.to_iso8601(s.last_pass_at),
          "parked" =>
            for(
              p <- s.parked,
              do: %{
                "key" => inspect(p.key),
                "reason" => inspect(p.reason),
                "attempts" => p.attempts
              }
            )
        }
    end
  end

  defp catch_exit(fun) do
    {:ok, fun.()}
  catch
    :exit, reason -> {:exit, reason}
  end

  defp count(db, type) when is_binary(db) do
    db
    |> Fact.read({:index, {Fact.EventTypeIndexer, nil}, type}, result: :record_id, eager: false)
    # an index can hold an id twice after a re-index (see Datumo.Store.Fact)
    |> Stream.uniq()
    |> Enum.count()
  end

  defp count(store, type), do: store |> Datumo.Store.read(Datumo.Query.types(type)) |> length()

  defp last(db, type, limit) when is_binary(db) do
    Fact.read(db, {:index, {Fact.EventTypeIndexer, nil}, type},
      direction: :backward,
      position: :end,
      count: limit * 2
    )
    |> Enum.uniq_by(& &1["event_id"])
    |> Enum.take(limit)
  end

  defp last(store, type, limit) do
    store
    |> Datumo.Store.read(Datumo.Query.types(type))
    |> Enum.take(-limit)
    |> Enum.reverse()
  end

  defp store(module), do: Datumo.Store.Personal.over(module, raw_store(module))

  defp raw_store(module) do
    case module.__datumo_store__() do
      nil -> raise ArgumentError, "#{inspect(module)} names no `store:`"
      {m, f, a} when is_atom(m) and is_atom(f) -> apply(m, f, a)
      fun when is_function(fun, 0) -> fun.()
      store -> store
    end
  end

  defp safely(fun) do
    fun.()
  rescue
    e -> %{"error" => Exception.message(e)}
  catch
    :exit, reason -> %{"error" => "exit: " <> inspect(reason)}
  end
end
