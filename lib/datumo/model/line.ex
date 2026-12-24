defmodule Datumo.Model.Line do
  @moduledoc """
  A step's line with its example values (since 0.7.92): the sticky note of
  the board, written where the step stands on the timeline.

      state_change "Open course" do
        command Slices.OpenCourse.OpenCourse,
          course_id: generated("c1", :id), title: "Elixir 101", capacity: 2

        event Slices.OpenCourse.CourseOpened,
          course_id: tag("c1"), title: "Elixir 101", capacity: 2
      end

  The values are the shape: each field is a key, in the order written, and
  its type is the value's (`infer/1`). Markers say what a value can't:

    * on a command: `generated(v)` (the server fills it: `generated(v, :id)`
      a new id, `generated(v, :now)` the time, `generated(v, actor: :field)`
      the caller's, `generated(v)` a leaf of the slice), `optional(v)` (it may
      be left out);
    * on an event: `tag(v)` (the field is a tag; `tag(v, as: :name)` names
      it; a `tag` inside a map tags that key's path), `personal(v, subject:
      …, purpose: …)` (see `Datumo.Model.event/2`), `derived(v)` (the
      decider computes it: it isn't the command's value carried over);
    * on either: `typed(v, type)` (the type the value can't say: `typed(nil,
      :string)`, `typed([], {:array, :string})`; `v` must cast exactly to it).

  A line with values becomes today's `fields:`, `generated:`, `optional:`,
  `tags:` and `personal:`, so the module the line names is checked against
  it as before. A line without values (`command Mod` or the options of
  before) is the old form: it still compiles; `Datumo.Rules.Stories` says
  which steps have no story yet. A line has values or `fields:`, never both.
  """

  alias Datumo.Model

  @markers [:tag, :generated, :optional, :personal, :typed, :derived]

  @old_options %{
    command: [:name, :fields, :generated, :optional, :labels, :values],
    event: [:fields, :tags, :personal]
  }

  @replaced %{
    command: [:fields, :generated, :optional],
    event: [:fields, :tags, :personal]
  }

  @allowed %{
    command: [:generated, :optional, :typed],
    event: [:tag, :personal, :typed, :derived]
  }

  @sources [:id, :now]

  @doc false
  # At compile time: a marker call (`tag("c1")`) becomes a value the model
  # reads when it resolves the line: `{:"$datumo", :tag, "c1", []}`.
  def markers(ast) do
    Macro.prewalk(ast, fn
      {name, _meta, [value]} when name in @markers ->
        {:{}, [], [:"$datumo", name, value, []]}

      {name, _meta, [value, second]} when name in @markers ->
        {:{}, [], [:"$datumo", name, value, second]}

      node ->
        node
    end)
  end

  @doc """
  Whether a line's options are values (the new form): some key isn't an
  option of before, or some value is a marker.
  """
  def values?(kind, opts) when is_list(opts) do
    Keyword.keyword?(opts) and not Keyword.has_key?(opts, :fields) and written?(kind, opts)
  end

  def values?(_kind, _opts), do: false

  @doc """
  Whether a line says `fields:` and values too: never both (the values are
  the shape).
  """
  def both?(kind, opts) when is_list(opts) do
    Keyword.keyword?(opts) and Keyword.has_key?(opts, :fields) and written?(kind, opts)
  end

  def both?(_kind, _opts), do: false

  defp written?(kind, opts) do
    opts != [] and
      (Enum.any?(Keyword.keys(opts), &(&1 not in @old_options[kind])) or marker?(opts))
  end

  defp marker?({:"$datumo", _, _, _}), do: true
  defp marker?(list) when is_list(list), do: Enum.any?(list, &marker?/1)
  defp marker?({_, _} = pair), do: pair |> Tuple.to_list() |> marker?()
  defp marker?(%_{}), do: false
  defp marker?(map) when is_map(map), do: map |> Map.to_list() |> marker?()
  defp marker?(_), do: false

  @doc """
  A line's values read: `{opts, story, problems}`. `opts` are the options
  of before the values stand for (`fields:`, `generated:`, …); `story` is
  `%{values:, sources:, derived:, typed:}`: the values without their
  markers, where each generated value comes from, the event fields the
  decider computes, the fields whose type a `typed` says.
  """
  def read(kind, module, opts) do
    say = &"#{inspect(module)}: #{&1}"

    old =
      for key <- @replaced[kind],
          Keyword.has_key?(opts, key),
          do:
            say.(
              "`#{key}:` on a line with values: the values are the shape now; " <>
                "say it with a marker (#{replacement(key)})"
            )

    names = Keyword.keys(opts)

    twice =
      for name <- Enum.uniq(names -- Enum.uniq(names)), do: say.("field #{name} is written twice")

    {fields, acc} =
      Enum.map_reduce(
        opts,
        %{
          problems: [],
          generated: [],
          optional: [],
          tags: [],
          personal: [],
          sources: [],
          derived: [],
          typed: []
        },
        fn {field, written}, acc ->
          {markers, core} = peel(written)
          problems = marker_problems(kind, field, markers) |> Enum.map(say)

          {type, type_problems} =
            case Keyword.fetch(markers, :typed) do
              {:ok, [type: type]} -> typed(field, type, plain(core))
              _ -> infer_field(field, core)
            end

          acc = %{acc | problems: acc.problems ++ problems ++ Enum.map(type_problems, say)}
          {{field, type, plain(core)}, collect(acc, field, markers, core)}
        end
      )

    fields_kw = for {field, type, _} <- fields, type != nil, do: {field, type}
    values = for {field, _, value} <- fields, do: {field, value}

    opts =
      case kind do
        :command ->
          [fields: fields_kw, generated: acc.generated, optional: acc.optional]

        :event ->
          [fields: fields_kw, tags: acc.tags] ++
            if(acc.personal != [], do: [personal: acc.personal], else: [])
      end

    story = %{
      values: values,
      sources: acc.sources,
      derived: acc.derived,
      typed: acc.typed
    }

    {opts, story, old ++ twice ++ acc.problems}
  end

  defp replacement(:fields), do: "the values say the fields and their types"
  defp replacement(:generated), do: "`generated(v)`"
  defp replacement(:optional), do: "`optional(v)`"
  defp replacement(:tags), do: "`tag(v)`"
  defp replacement(:personal), do: "`personal(v, subject: …, purpose: …)`"

  # A value's markers, outermost first, and the value inside them.
  defp peel({:"$datumo", name, inner, opts}) do
    {more, core} = peel(inner)
    {[{name, marker_opts(name, opts)} | more], core}
  end

  defp peel(value), do: {[], value}

  defp marker_opts(:typed, type), do: [type: type]

  defp marker_opts(:generated, source) when is_atom(source) and source != nil,
    do: [source: source]

  defp marker_opts(_name, opts), do: opts

  defp marker_problems(kind, field, markers) do
    names = Keyword.keys(markers)

    for(
      name <- Enum.uniq(names),
      name not in @allowed[kind],
      do: "#{field}: `#{name}(…)` doesn't go on #{article(kind)}"
    ) ++
      for(
        name <- Enum.uniq(names -- Enum.uniq(names)),
        do: "#{field}: `#{name}(…)` twice"
      ) ++
      for(
        {:generated, opts} <- markers,
        problem <- source_problems(opts),
        do: "#{field}: #{problem}"
      )
  end

  defp article(:command), do: "a command"
  defp article(:event), do: "an event"

  defp source_problems([]), do: []
  defp source_problems(source: source) when source in @sources, do: []
  defp source_problems(actor: field) when is_atom(field), do: []

  defp source_problems(other),
    do: [
      "`generated(v, …)` takes :id, :now or actor: :field (or nothing: a leaf), " <>
        "not #{inspect(other)}"
    ]

  defp collect(acc, field, markers, core) do
    acc =
      Enum.reduce(markers, acc, fn
        {:generated, opts}, acc ->
          source =
            case opts do
              [source: source] -> source
              [actor: f] -> {:actor, f}
              _ -> :leaf
            end

          %{acc | generated: acc.generated ++ [field], sources: acc.sources ++ [{field, source}]}

        {:optional, _}, acc ->
          %{acc | optional: acc.optional ++ [field]}

        {:tag, opts}, acc ->
          %{acc | tags: acc.tags ++ [tag(field, [field], opts)]}

        {:personal, opts}, acc ->
          %{acc | personal: acc.personal ++ [{field, opts}]}

        {:derived, _}, acc ->
          %{acc | derived: acc.derived ++ [field]}

        {:typed, _}, acc ->
          %{acc | typed: acc.typed ++ [field]}
      end)

    # Tags inside a map or a list: the path to them.
    %{acc | tags: acc.tags ++ nested_tags(core, [field])}
  end

  defp tag(field, [field], opts) do
    case Keyword.fetch(opts, :as) do
      {:ok, name} -> {name, [field]}
      :error -> field
    end
  end

  defp tag(_field, path, opts) do
    name = Keyword.get_lazy(opts, :as, fn -> Datumo.Event.Any.tag_name(List.last(path)) end)
    {name, path}
  end

  defp nested_tags(list, path) when is_list(list), do: Enum.flat_map(list, &nested_tags(&1, path))
  defp nested_tags(%_{}, _path), do: []

  defp nested_tags(map, path) when is_map(map) do
    Enum.flat_map(map, fn {key, value} ->
      case peel(value) do
        {markers, core} ->
          for({:tag, opts} <- markers, do: tag(nil, path ++ [key], opts)) ++
            nested_tags(core, path ++ [key])
      end
    end)
  end

  defp nested_tags(_value, _path), do: []

  @doc "A value without its markers, at any depth."
  def plain({:"$datumo", _, inner, _}), do: plain(inner)
  def plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  def plain(%_{} = struct), do: struct
  def plain(map) when is_map(map), do: Map.new(map, fn {k, v} -> {k, plain(v)} end)
  def plain(value), do: value

  defp typed(field, type, value) do
    cond do
      not Model.field_type?(type) ->
        {nil,
         [
           "#{field}: `typed(…, #{inspect(type)})`: a type is one of Ecto's the model takes " <>
             "or {:array, type}"
         ]}

      (problem = cast_problem(type, value)) != nil ->
        {type, ["#{field}: `typed(…, #{inspect(type)})`: the value #{problem}"]}

      true ->
        {type, []}
    end
  end

  defp infer_field(field, value) do
    case infer(plain(value)) do
      {:ok, type} -> {type, []}
      {:error, why} -> {nil, ["#{field}: #{why}"]}
    end
  end

  @doc """
  A value's type: `{:ok, type}`, or `{:error, why}` when the value can't
  say it. A string is `:string`, a whole number `:integer`, a number with a
  point `:float`, `Decimal.new("9.5")` `:decimal`, `true`/`false`
  `:boolean`, `~D[…]` `:date`, `~T[…]` `:time`, `~U[…]` `:utc_datetime`,
  `~N[…]` `:naive_datetime`, a map `:map`, a list `{:array, type}` when its
  elements agree.
  """
  def infer(nil), do: {:error, "nil has no type: write `typed(nil, :string)` (or the type)"}
  def infer(value) when is_boolean(value), do: {:ok, :boolean}

  def infer(value) when is_atom(value),
    do: {:error, "#{inspect(value)} is an atom: write a string (#{inspect(to_string(value))})"}

  def infer(value) when is_binary(value), do: {:ok, :string}
  def infer(value) when is_integer(value), do: {:ok, :integer}
  def infer(value) when is_float(value), do: {:ok, :float}
  def infer(%Decimal{}), do: {:ok, :decimal}
  def infer(%Date{}), do: {:ok, :date}
  def infer(%Time{}), do: {:ok, :time}
  def infer(%DateTime{}), do: {:ok, :utc_datetime}
  def infer(%NaiveDateTime{}), do: {:ok, :naive_datetime}

  def infer(%module{}),
    do: {:error, "a %#{inspect(module)}{} has no field type: write a map"}

  def infer(map) when is_map(map), do: {:ok, :map}

  def infer([]),
    do: {:error, "[] has no element type: write `typed([], {:array, :string})` (or the type)"}

  def infer(list) when is_list(list) do
    types = Enum.map(list, &infer/1)

    case Enum.uniq(types) do
      [{:ok, type}] -> {:ok, {:array, type}}
      _ -> {:error, "its elements aren't of one type: write `typed(…, {:array, type})`"}
    end
  end

  def infer(value), do: {:error, "#{inspect(value)} has no field type"}

  @doc """
  `nil` when `value` is `type`'s exactly (it casts to itself); what's wrong
  otherwise. `nil` is any type's; an integer is a decimal's or a float's.
  """
  def cast_problem(_type, nil), do: nil

  def cast_problem(type, value) do
    case cast(type, value) do
      {:ok, cast} ->
        if same?(cast, value),
          do: nil,
          else: "is #{inspect(value)}, which casts to #{inspect(cast)}: write that"

      :error ->
        "is #{inspect(value)}, which isn't one"
    end
  end

  @doc false
  def cast(type, value) do
    case Ecto.Type.cast(type, value) do
      {:ok, cast} -> {:ok, cast}
      _ -> :error
    end
  rescue
    _ -> :error
  end

  @doc false
  def same?(%Decimal{} = cast, value) when is_integer(value), do: Decimal.equal?(cast, value)
  def same?(cast, value) when is_float(cast) and is_integer(value), do: cast == value
  def same?(%Decimal{} = cast, %Decimal{} = value), do: Decimal.equal?(cast, value)
  def same?(cast, value), do: cast === value

  @doc """
  A repeat's line (`Datumo.Model.repeats/2`): values only, every field of the
  original's, each of its type. `{values, problems}`.
  """
  def read_repeat(module, opts, fields) do
    say = &"#{inspect(module)}: #{&1}"

    cond do
      not Keyword.keyword?(opts) or opts == [] ->
        {nil, [say.("a repeat's line says every field's value (field: value, …)")]}

      marker?(opts) ->
        {nil,
         [
           say.("a repeat's line has values only: its markers are the original's line's")
         ]}

      true ->
        types = Map.new(fields || [])
        written = Keyword.keys(opts)

        problems =
          for(
            name <- Enum.uniq(written -- Enum.uniq(written)),
            do: say.("field #{name} is written twice")
          ) ++
            for(
              {name, _} <- fields || [],
              name not in written,
              do: say.("field #{name} has no value: a repeat's line says every field")
            ) ++
            for(
              {name, value} <- opts,
              problem <-
                case Map.fetch(types, name) do
                  :error ->
                    ["field #{name} isn't the original's"]

                  {:ok, type} ->
                    case cast_problem(type, value) do
                      nil -> []
                      p -> ["field #{name} (#{Model.field_type_name(type)}) #{p}"]
                    end
                end,
              do: say.(problem)
            )

        {opts, problems}
    end
  end
end
