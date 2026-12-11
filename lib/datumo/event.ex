defprotocol Datumo.Event do
  @moduledoc """
  A domain event, declared on its struct:

      @derive {Datumo.Event,
               type: "PlotRegistered",
               tags: [:plot_id, :owner_id, region: [:address, "regionId"]]}
      defstruct [:plot_id, :owner_id, :address, :registered_at]

  * `type` is the event's title on the board, verbatim. It is what the store
    keeps and what other slices match on, so it never comes from the module
    name: renaming a module must not rename a fact.
  * `tags` are the board's fields with `idAttribute: true` or `tag: true`.
    `:plot_id` gives `"plot:<value>"`. A subfield goes by its path:
    `region: [:address, "regionId"]` gives `"region:<value>"`. Through a list,
    one tag per element: `lot: [:lots, :lot_id]`. A nil value gives no tag.

  `to_event/1` returns `%{type:, data:, tags:}`, the shape FACT and UmaDB both
  store.
  """

  def to_event(event)
end

defimpl Datumo.Event, for: Any do
  defmacro __deriving__(module, _struct, opts) do
    type = Keyword.fetch!(opts, :type)

    {:ok, tags} = Datumo.Event.Any.tag_paths(Keyword.get(opts, :tags, []))

    quote do
      defimpl Datumo.Event, for: unquote(module) do
        def to_event(event) do
          %{
            type: unquote(type),
            data: Map.from_struct(event),
            tags: Datumo.Event.Any.tags(event, unquote(Macro.escape(tags)))
          }
        end

        def spec,
          do: %{
            type: unquote(type),
            tags: unquote(Enum.map(tags, &elem(&1, 0))),
            paths: unquote(Macro.escape(tags))
          }
      end
    end
  end

  def to_event(event), do: raise(Protocol.UndefinedError, protocol: Datumo.Event, value: event)

  @doc false
  # The tags as `@derive` (and the model's `event … tags:`) write them, as
  # `{name, [field | path]}`: `:plot_id` → `{"plot", [:plot_id]}`.
  def tag_paths(tags) when is_list(tags) do
    paths =
      for tag <- tags do
        case tag do
          {name, [_ | _] = path} when is_atom(name) or is_binary(name) -> {to_string(name), path}
          field when is_atom(field) -> {tag_name(field), [field]}
          _ -> :error
        end
      end

    if :error in paths, do: :error, else: {:ok, paths}
  end

  def tag_paths(_tags), do: :error

  @doc false
  # The inverse: paths as `@derive` writes them (`:plot_id`, or
  # `region: [:address, "regionId"]`).
  def derive_tags(paths) do
    for {name, path} <- paths do
      case path do
        [field] when is_atom(field) ->
          if tag_name(field) == name, do: field, else: {String.to_atom(name), path}

        path ->
          {String.to_atom(name), path}
      end
    end
  end

  @doc false
  def tag_name(field), do: field |> to_string() |> String.replace_suffix("_id", "")

  @doc false
  def tags(event, specs) do
    for {name, [field | path]} <- specs,
        value <- values(Map.get(event, field), path),
        uniq: true,
        do: "#{name}:#{value}"
  end

  defp values(nil, _path), do: []
  defp values(list, path) when is_list(list), do: Enum.flat_map(list, &values(&1, path))
  defp values(value, []), do: [value]
  defp values(map, [key | rest]) when is_map(map), do: values(Map.get(map, key), rest)
  defp values(_value, _path), do: []
end
