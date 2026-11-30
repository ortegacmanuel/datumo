defmodule Datumo.Query do
  @moduledoc ~S"""
  What a slice reads: events by type, by tag and, rarely, by data. The shape of
  a [DCB](https://dcb.events) query, independent of the store.

      import Datumo.Query

      types(["BookAdded", "BookLent"]) |> tags(["book:#{id}"])

  * **Types** combine with OR: the event is one of them.
  * **Tags** combine with AND: the event carries all of them.
  * **Data** pairs combine with AND across keys and OR within a key:
    `data(status: ["open", "late"], branch: "north")`.
  * A **list** of query items is a composite query: OR between items. `join/1`
    builds one, and folds `:all` and `:none` the way the store does.

  `:all` matches every event and `:none` matches nothing. `join([])` is `:all`:
  an append condition with nothing in it conflicts with everything, which is
  the safe reading.

  The functions mirror `Fact.QueryItem` one to one (`types/1,2`, `tags/1,2`,
  `data/1,2`, `join/1`, with the same normalisation), so moving a slice from
  `Fact.QueryItem` to `Datumo.Query` is a rename. The store adapter translates.
  """

  defstruct types: [], tags: [], data: []

  @type item :: %__MODULE__{
          types: [String.t()],
          tags: [String.t()],
          data: [{atom(), [term()]}]
        }
  @type t :: item() | [item()] | :all | :none

  @doc "Events of any of these types. A string or a list."
  def types(query \\ %__MODULE__{}, types)
  def types(:none, _types), do: :none
  def types(:all, types), do: types(%__MODULE__{}, types)
  def types(%__MODULE__{} = q, type) when is_binary(type), do: types(q, [type])

  def types(%__MODULE__{} = q, types) when is_list(types) do
    unless Enum.all?(types, &is_binary/1), do: raise(ArgumentError, "invalid event type")
    %{q | types: normalize(types ++ q.types)}
  end

  def types(_, _), do: raise(ArgumentError, "invalid event type")

  @doc "Events carrying all of these tags. A string or a list."
  def tags(query \\ %__MODULE__{}, tags)
  def tags(:none, _tags), do: :none
  def tags(:all, tags), do: tags(%__MODULE__{}, tags)
  def tags(%__MODULE__{} = q, tag) when is_binary(tag), do: tags(q, [tag])

  def tags(%__MODULE__{} = q, tags) when is_list(tags) do
    unless Enum.all?(tags, &is_binary/1), do: raise(ArgumentError, "invalid event tag")
    %{q | tags: normalize(tags ++ q.tags)}
  end

  def tags(_, _), do: raise(ArgumentError, "invalid event tag")

  @doc """
  Events whose data matches: a keyword list, a value or a list of values per
  key. Stores index data poorly or not at all; prefer tags.
  """
  def data(query \\ %__MODULE__{}, data)
  def data(:none, _data), do: :none
  def data(:all, data), do: data(%__MODULE__{}, data)

  def data(%__MODULE__{} = q, data) when is_list(data) do
    unless Keyword.keyword?(data), do: raise(ArgumentError, "invalid data keyword")
    %{q | data: normalize_data(data ++ q.data)}
  end

  def data(_, _), do: raise(ArgumentError, "invalid data keyword")

  @doc """
  A composite query: OR between the items. `[]` and any `:all` give `:all`;
  only `:none`s give `:none`; duplicates go; a single item is returned as is.
  """
  def join([]), do: :all

  def join(items) when is_list(items) do
    unless Enum.all?(items, &query_item?/1), do: raise(ArgumentError, "invalid query item")

    cond do
      Enum.all?(items, &(&1 == :none)) ->
        :none

      Enum.any?(items, &(&1 == :all)) ->
        :all

      true ->
        case items |> Enum.reject(&(&1 == :none)) |> Enum.uniq() |> Enum.sort() do
          [single] -> single
          many -> many
        end
    end
  end

  @doc "The items of a query, as a list (`:all` and `:none` as they are)."
  def items(items) when is_list(items), do: items
  def items(item), do: [item]

  @doc """
  Whether `query` selects `event`, a record as a store returns it
  (`"event_type"`, `"event_tags"`, `"event_data"` …). The one in-memory match:
  the FACT adapter finishes its index reads with it, the memory store and
  `Datumo.Scenario` read with it. `test/datumo/store_test.exs` holds it against
  FACT's own scan.
  """
  def selects?(:all, _event), do: true
  def selects?(:none, _event), do: false
  def selects?(items, event) when is_list(items), do: Enum.any?(items, &selects?(&1, event))

  def selects?(%__MODULE__{types: types, tags: tags, data: data}, event) do
    type_ok?(event, types) and tags_ok?(event, tags) and data_ok?(event, data)
  end

  defp type_ok?(_event, []), do: true
  defp type_ok?(event, types), do: event["event_type"] in types

  defp tags_ok?(_event, []), do: true

  defp tags_ok?(event, tags) do
    on_event = MapSet.new(event["event_tags"] || [])
    Enum.all?(tags, &MapSet.member?(on_event, &1))
  end

  defp data_ok?(_event, []), do: true

  defp data_ok?(event, data) do
    Enum.all?(data, fn {key, values} ->
      value = (event["event_data"] || %{})[to_string(key)]
      Enum.any?(values, &(to_string(&1) == to_string(value)))
    end)
  end

  defp query_item?(%__MODULE__{}), do: true
  defp query_item?(atom) when atom in [:all, :none], do: true
  defp query_item?(_), do: false

  defp normalize(list), do: list |> Enum.uniq() |> Enum.sort()

  defp normalize_data(data) do
    data
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      Map.update(acc, key, List.wrap(value), &(&1 ++ List.wrap(value)))
    end)
    |> Enum.map(fn {key, values} -> {key, normalize(values)} end)
    |> Enum.sort()
  end
end
