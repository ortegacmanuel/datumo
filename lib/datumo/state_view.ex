defmodule Datumo.StateView do
  @moduledoc """
  Behaviour for read slices (read models), and the read that serves them.

  Pick from history, fold into current state, project what the screen gets.
  There is no table and no materialised projection: the view is computed on
  every call, by `read/3`.

    * `query/1` — what to read, from the call's arguments.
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
  """

  @callback query(args :: term()) :: term()
  @callback next_query(state :: term()) :: term() | nil
  @callback initial_state() :: term()
  @callback apply_event(state :: term(), event :: map()) :: term()
  @callback project(state :: term(), args :: term()) :: term()

  @callback scope(actor :: term()) :: term()
  @callback args(params :: map()) :: term()
  @callback visible?(view :: term(), actor :: term()) :: boolean()

  @optional_callbacks next_query: 1, project: 2, scope: 1, args: 1, visible?: 2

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
