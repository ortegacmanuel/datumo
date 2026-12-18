defmodule Datumo.Model.Shape do
  @moduledoc """
  A read model's shape (since 0.7.59): what it `returns:` (`:list` of rows
  or `:one` record), the `fields:` of a row or the record, and the `args:`
  a caller sends. See «Its shape» in `Datumo.Model.read_model/2`.

  `problems/2` checks a view's value against it: what each scenario of the
  view does when it runs (`Datumo.Model.Test`).
  """

  alias Datumo.Model.Element

  @returns [:list, :one]

  @doc false
  # A read model's `returns:` and `args:` from its options (its `fields:`
  # are read as a command's): `{%{returns:, args:}, problems}`.
  def declared(module, opts, fields) do
    say = &"#{inspect(module)}: #{&1}"
    returns = Keyword.get(opts, :returns)
    args = Keyword.get(opts, :args)
    next_step = Keyword.get(opts, :next_step)

    returns_problems =
      cond do
        returns in @returns ->
          []

        returns != nil ->
          [say.("`returns:` is :list or :one, not #{inspect(returns)}")]

        fields != nil ->
          [say.("`fields:` says a row's fields: it needs `returns: :list` or `:one`")]

        args != nil ->
          [say.("`args:` goes with `returns: :list` or `:one`")]

        true ->
          []
      end

    {args, args_problems} =
      cond do
        args == nil ->
          {nil, []}

        Keyword.keyword?(args) and args != [] ->
          {args,
           for(
             {name, type} <- args,
             not Datumo.Model.field_type?(type),
             do: say.("`args:` #{name} has the type #{inspect(type)}, not a field's type")
           )}

        true ->
          {nil, [say.("`args:` is a keyword list (name: type), not #{inspect(args)}")]}
      end

    next_step_problems =
      cond do
        next_step == nil ->
          []

        not is_atom(next_step) ->
          [say.("`next_step:` is a field's name, not #{inspect(next_step)}")]

        fields == nil ->
          [say.("`next_step: #{inspect(next_step)}` is one of its `fields:`, and it has none")]

        fields[next_step] != :string ->
          [say.("`next_step: #{inspect(next_step)}` is one of its `fields:`, of type :string")]

        true ->
          []
      end

    {%{
       returns: if(returns in @returns, do: returns),
       args: args,
       next_step: if(next_step_problems == [], do: next_step)
     }, returns_problems ++ args_problems ++ next_step_problems}
  end

  @doc """
  A view's next steps in `value` (its rows, or its record): the values of
  its `next_step:` field, without `nil`, in order, once each.
  """
  def next_steps(%Element{next_step: nil}, _value), do: []

  def next_steps(%Element{next_step: field}, value) do
    value
    |> List.wrap()
    |> Enum.flat_map(fn row ->
      if is_map(row), do: List.wrap(fetch_value(row, field)), else: []
    end)
    |> Enum.uniq()
  end

  defp fetch_value(row, field) do
    case fetch(row, field) do
      {:ok, value} -> value
      :error -> nil
    end
  end

  @doc """
  What's wrong with `value` as `read_model`'s view, as messages; `[]` when
  it fits, or when the read model says no shape (`returns: nil`). At most
  five, the first rows first.
  """
  def problems(%Element{returns: nil}, _value), do: []

  def problems(%Element{returns: :one, fields: fields}, value) do
    cond do
      value == nil -> []
      is_map(value) and not is_struct(value) -> row(value, fields, "the view")
      true -> ["returns: :one is a map or nil, and the view is #{inspect(value, limit: 5)}"]
    end
  end

  def problems(%Element{returns: :list, fields: fields}, value) do
    if is_list(value) do
      value
      |> Enum.with_index(1)
      |> Enum.flat_map(fn
        {row, i} when is_map(row) and not is_struct(row) -> row(row, fields, "row #{i}")
        {row, i} -> ["row #{i} isn't a map: #{inspect(row, limit: 5)}"]
      end)
      |> Enum.take(5)
    else
      ["returns: :list is a list of rows, and the view is #{inspect(value, limit: 5)}"]
    end
  end

  defp row(_map, nil, _where), do: []

  # A field a row doesn't have is nil: a list may mix kinds of rows (a
  # person, an invitation), each with the fields it has. A row with none of
  # the shape's fields isn't one of its rows.
  defp row(map, fields, where) do
    if fields != [] and Enum.all?(fields, fn {name, _} -> fetch(map, name) == :error end) do
      ["#{where} has none of the fields #{Enum.map_join(fields, ", ", &elem(&1, 0))}"]
    else
      for {name, type} <- fields, problem <- field(map, name, type), do: "#{where}: #{problem}"
    end
  end

  defp field(map, name, type) do
    case fetch(map, name) do
      :error ->
        []

      {:ok, nil} ->
        []

      {:ok, value} ->
        if of_type?(value, type),
          do: [],
          else: ["#{name} is #{inspect(value, limit: 5)}, not #{inspect(type)}"]
    end
  end

  defp fetch(map, name) do
    case Map.fetch(map, name) do
      :error -> Map.fetch(map, to_string(name))
      found -> found
    end
  end

  @doc false
  # Whether a view's value has a field's type. Dates and times may also be
  # their ISO 8601 strings (a view folded from events' JSON data).
  def of_type?(v, :string), do: is_binary(v) or is_atom(v)
  def of_type?(v, :integer), do: is_integer(v)
  def of_type?(v, :float), do: is_number(v)
  def of_type?(v, :decimal), do: is_number(v) or is_struct(v, Decimal) or decimal_string?(v)
  def of_type?(v, :boolean), do: is_boolean(v)
  def of_type?(v, :map), do: is_map(v)
  def of_type?(v, :date), do: is_struct(v, Date) or iso?(v, &Date.from_iso8601/1)
  def of_type?(v, :time), do: is_struct(v, Time) or iso?(v, &Time.from_iso8601/1)

  def of_type?(v, :utc_datetime),
    do: is_struct(v, DateTime) or iso?(v, &DateTime.from_iso8601/1)

  def of_type?(v, :naive_datetime),
    do: is_struct(v, NaiveDateTime) or iso?(v, &NaiveDateTime.from_iso8601/1)

  def of_type?(v, {:array, type}),
    do: is_list(v) and Enum.all?(v, &(is_nil(&1) or of_type?(&1, type)))

  def of_type?(_v, _type), do: true

  defp iso?(v, parse) when is_binary(v),
    do: match?({:ok, _}, parse.(v)) or match?({:ok, _, _}, parse.(v))

  defp iso?(_v, _parse), do: false

  defp decimal_string?(v) when is_binary(v), do: match?({_, ""}, Float.parse(v))
  defp decimal_string?(_v), do: false
end
