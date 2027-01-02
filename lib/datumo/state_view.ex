defmodule Datumo.StateView do
  @moduledoc """
  Behaviour for read slices (read models), and the read that serves them.

  Pick from history, fold into current state, project what the screen gets.
  There is no table and no materialised projection: the view is computed on
  every call, by `read/3`.

    * `query/1` — what to read, from the call's arguments. `use
      Datumo.StateView` (since 0.7.95) gives one from the model: the view's
      `reads`; write it to narrow by tags.
    * `next_query/1` (optional) — what else to read, given what's folded so
      far: the plots of the receptions of a lot can't be named before the lot
      is read. It returns every follow-up query the state implies; `read/3`
      reads only the ones it hasn't read yet and stops when none are new.
    * `initial_state/0`, `apply_event/2` — the fold.
    * `project/2` (optional) — the read model, from the folded state and the
      call's arguments. Without it, the state is the read model.
    * `scope/1` (optional) — the arguments the actor's identity imposes:
      merged over the caller's when both are maps, replacing them otherwise
      (a read model keyed by one id returns that id) (`Datumo.Entry`).
    * `visible?/2` (optional) — for a view of one record read by its id
      (a lot from the URL): whether `actor` may see it. When false, the
      model's `read/3` returns `nil`, as for a record that doesn't exist
      (`Datumo.Entry`). Ownership of a view's rows is `scope/1`'s.
    * `args/1` (optional) — a web request's query params (string keys) as
      this read model's arguments (`Datumo.Web`).
    * `generated/1` (optional, since 0.7.113) — the arguments the server
      fills, as a command's `generated/1` does: today's date, above all. A
      map with atom keys, from the actor; merged over the caller's, who
      can't send them, on every way in (`Datumo.Entry`). The fold and
      `project/2` then never read the clock, and a scenario gives the date
      in its `read`:

          def generated(_actor), do: %{today: Date.utc_today()}

          def project(loans, %{today: today}), do: …

      A to-do view worked by a processor gets its arguments from
      `todo_args/0` instead (`Datumo.Processor`).
  """

  @doc """
  The behaviour, and (since 0.7.95) a `query/1` from the model: the events
  the view's steps read, their union (`Datumo.Model.reads/1` of the slice),
  so the list is said once, on the timeline.

      defmodule Courses.Slices.CourseCatalogue.ReadModel do
        use Datumo.StateView
        …
      end

  The model is the one by the module's namespace (`Courses.Slices.…` →
  `Courses.Model`), or `use Datumo.StateView, model: MyApp.Model`. It's
  looked up when the view is read, not when it compiles. A read model that
  reads by tag or by its arguments writes its own `query/1`, which wins.
  """
  defmacro __using__(opts) do
    model = Keyword.get(opts, :model)

    quote do
      @behaviour Datumo.StateView

      @impl true
      def query(_args), do: Datumo.StateView.model_query(__MODULE__, unquote(model))

      defoverridable query: 1
    end
  end

  @doc false
  def model_query(read_model, model) do
    model = model || model_of(read_model)
    Code.ensure_loaded!(model)

    slice =
      Enum.find_value(Datumo.Model.slices(model.__datumo_model__()), fn
        {_, %Datumo.Model.Slice{type: :state_view, read_model: %{module: ^read_model}} = s} -> s
        _ -> nil
      end) ||
        raise ArgumentError,
              "#{inspect(read_model)}: no view of #{inspect(model)} has it as its read model; " <>
                "write its query/1, or name the model (use Datumo.StateView, model: …)"

    if slice.reads == [], do: :none, else: Datumo.Query.types(slice.reads)
  end

  defp model_of(read_model) do
    parts = Module.split(read_model)

    case Enum.find_index(parts, &(&1 == "Slices")) do
      nil ->
        raise ArgumentError,
              "#{inspect(read_model)} isn't under a Slices namespace: " <>
                "name its model (use Datumo.StateView, model: …)"

      i ->
        Module.concat(Enum.take(parts, i) ++ ["Model"])
    end
  end

  @callback query(args :: term()) :: term()
  @callback next_query(state :: term()) :: term() | nil
  @callback initial_state() :: term()
  @callback apply_event(state :: term(), event :: map()) :: term()
  @callback project(state :: term(), args :: term()) :: term()

  @callback scope(actor :: term()) :: term()
  @callback args(params :: map()) :: term()
  @callback generated(actor :: term()) :: map()
  @callback visible?(view :: term(), actor :: term()) :: boolean()

  @optional_callbacks next_query: 1, project: 2, scope: 1, args: 1, generated: 1, visible?: 2

  @doc """
  `args` with what the server fills (`generated/1`) over them, for `actor`.
  The caller's own value for a generated argument is dropped, by its atom or
  its string key. Without `generated/1`, `args` as they are.
  """
  def with_generated(read_model, args, actor) do
    if Datumo.Exported.exported?(read_model, :generated, 1),
      do: generate(read_model, args, read_model.generated(actor)),
      else: args
  end

  defp generate(_read_model, nil, generated), do: generated

  defp generate(_read_model, args, generated) when is_map(args) and not is_struct(args),
    do: args |> Map.drop(names(generated)) |> Map.merge(generated)

  defp generate(read_model, args, _generated) do
    raise ArgumentError,
          "#{inspect(read_model)} has generated/1, so its arguments are a map, " <>
            "not #{inspect(args)}: name them, and read them by name in query/1 and project/2"
  end

  @doc """
  The arguments the server fills, as atoms and strings: what a caller isn't
  asked for. `[]` without `generated/1`, or when it needs a particular actor.
  """
  def generated_names(read_model) do
    if Datumo.Exported.exported?(read_model, :generated, 1),
      do: names(read_model.generated(:system)),
      else: []
  rescue
    _ -> []
  end

  defp names(generated), do: Enum.flat_map(Map.keys(generated), &[&1, to_string(&1)])

  def read(db, read_model, args) do
    {view, _items} = view(read_model, args, &Datumo.Store.read(db, &1))
    view
  end

  @doc """
  The read with the store passed in: `read_model.query(args)`, then `next_query/1`
  until nothing new, the fold, and `project/2`. Returns `{view,
  every_query_item_read}`. Production reads the store; `Datumo.Scenario` reads the
  scenario's `given`, so a test runs this same code.
  """
  def view(read_model, args, read) do
    Code.ensure_loaded!(read_model)
    first = List.wrap(read_model.query(args))
    {state, items} = follow(read, read_model, read.(first), MapSet.new(first))

    view =
      if Datumo.Exported.exported?(read_model, :project, 2),
        do: read_model.project(state, args),
        else: state

    {view, MapSet.to_list(items)}
  end

  defp follow(read_fun, read_model, events, read) do
    state = Enum.reduce(events, read_model.initial_state(), &read_model.apply_event(&2, &1))

    new =
      if Datumo.Exported.exported?(read_model, :next_query, 1),
        do:
          state
          |> read_model.next_query()
          |> List.wrap()
          |> Enum.reject(&MapSet.member?(read, &1)),
        else: []

    case new do
      [] ->
        {state, read}

      items ->
        events =
          (events ++ read_fun.(items))
          |> Enum.uniq_by(& &1["event_id"])
          |> Enum.sort_by(& &1["store_position"])

        follow(read_fun, read_model, events, MapSet.union(read, MapSet.new(items)))
    end
  end
end
