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
      the caller's, `generated(v)` a leaf of the slice: `<Slice>.Input.generated/2`),
      `optional(v)` (it may be left out), `one_of(v, [...])` (the values it
      may have, since 0.7.95: the command refuses any other, its schema
      publishes them);
    * on an event: `tag(v)` (the field is a tag; `tag(v, as: :name)` names
      it; a `tag` inside a map tags that key's path), `personal(v, subject:
      …, purpose: …)` (see `Datumo.Model.event/2`), `derived(v)` (the
      decider computes it: it isn't the command's value carried over);
    * on either: `typed(v, type)` (the type the value can't say: `typed(nil,
      :string)`, `typed([], {:array, :string})`; `v` must cast exactly to it).

  A command line keeps its display name among its values (since 0.7.110):
  `name: "Open a course"`, a plain string, is the words on its sticky note;
  a field called `name` says it with a marker (`typed("Ana", :string)`,
  `personal(…)`, `optional(…)`).

  A line with values becomes today's `fields:`, `generated:`, `optional:`,
  `tags:` and `personal:`, so the module the line names is checked against
  it as before. A line without values (`command Mod` or the options of
  before) is the old form: it still compiles; `Datumo.Rules.Stories` says
  which steps have no story yet. A line has values or `fields:`, never both.
  """

  alias Datumo.Model

  @markers [:tag, :generated, :optional, :personal, :typed, :derived, :from, :step, :one_of]

  @old_options %{
    command: [:name, :fields, :generated, :optional, :labels, :values],
    event: [:fields, :tags, :personal]
  }

  @replaced %{
    command: [:fields, :generated, :optional],
    event: [:fields, :tags, :personal]
  }

  @allowed %{
    command: [:generated, :optional, :typed, :one_of],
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
    {display, opts} = display_name(kind, opts)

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
          one_of: [],
          sources: [],
          derived: [],
          typed: []
        },
        fn {field, written}, acc ->
          {markers, core} = peel(written)
          problems = marker_problems(kind, field, markers, core) |> Enum.map(say)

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
          [fields: fields_kw, generated: acc.generated, optional: acc.optional] ++
            if(acc.one_of != [], do: [one_of: acc.one_of], else: [])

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

    {display ++ opts, story, old ++ twice ++ acc.problems}
  end

  # A command line's `name:` with a plain string is its display name (the
  # words on its sticky note), as before the values; with a marker
  # (`personal(…)`, `typed(…)`, …) it is a field called name.
  defp display_name(:command, opts) do
    case Keyword.fetch(opts, :name) do
      {:ok, name} when is_binary(name) -> {[name: name], Keyword.delete(opts, :name)}
      _ -> {[], opts}
    end
  end

  defp display_name(_kind, opts), do: {[], opts}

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

  defp marker_opts(:one_of, values), do: [in: values]

  defp marker_opts(_name, opts), do: opts

  defp marker_problems(kind, field, markers, core) do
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
      ) ++
      for(
        {:one_of, [in: values]} <- markers,
        problem <- one_of_problems(values, plain(core)),
        do: "#{field}: #{problem}"
      )
  end

  defp one_of_problems(values, value) do
    cond do
      not (is_list(values) and values != []) ->
        ["`one_of(v, [...])` takes the list of the values it may have"]

      value not in values ->
        ["#{inspect(value)} isn't one of #{inspect(values)}"]

      true ->
        []
    end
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

        {:one_of, [in: values]}, acc ->
          %{acc | one_of: acc.one_of ++ [{field, values}]}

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

  # A view's line (since 0.7.94): `read_model Mod, args: [...], rows: [...]`
  # or `row: [...]`. The options that aren't the step's values.
  @view_options [:name, :labels, :values, :reads_purposes]
  @view_values [:args, :rows, :row]
  @view_replaced [:fields, :returns, :next_step]

  @doc """
  Whether a read model's line shows its values (since 0.7.94): it says
  `rows:` or `row:`.
  """
  def view_values?(opts) when is_list(opts),
    do: Keyword.keyword?(opts) and (Keyword.has_key?(opts, :rows) or Keyword.has_key?(opts, :row))

  def view_values?(_opts), do: false

  @doc """
  A view's line read (since 0.7.94): `{opts, story, problems}`. `opts` are
  the options of before it stands for (`returns:`, `args:` types, and when
  it shows a row, `fields:` and `next_step:`); `story` is `%{args:, rows:,
  one:, fields:, marks:, typed:}`: the args as a map (`nil` without
  `args:`), the rows as maps (`rows:`) or the record (`row:`, `nil` for
  none), whether it's one record, the row fields with their types (`nil`
  when no row shows), whether it shows a row (`shows`), each field's marker (`{:derived, from}`, `{:from,
  "Event.field"}`, `:step`).
  """
  def read_view(module, opts) do
    say = &"#{inspect(module)}: #{&1}"

    old =
      for key <- @view_replaced,
          Keyword.has_key?(opts, key),
          do:
            say.(
              "`#{key}:` on a line with rows: the rows are the shape now" <>
                if(key == :next_step, do: " (mark the field `step(\"…\")`)", else: "")
            )

    unknown =
      for key <- Keyword.keys(opts) -- (@view_options ++ @view_values ++ @view_replaced),
          do: say.("unknown option #{inspect(key)} on a read model's line")

    both =
      if Keyword.has_key?(opts, :rows) and Keyword.has_key?(opts, :row),
        do: [say.("`rows:` (a list) or `row:` (one record), not both")],
        else: []

    {args, args_types, args_problems} = view_args(Keyword.get(opts, :args))
    one = Keyword.has_key?(opts, :row)

    {rows, row_problems} =
      if one do
        case Keyword.get(opts, :row) do
          nil -> {[], []}
          row -> rows([row])
        end
      else
        case Keyword.get(opts, :rows) do
          list when is_list(list) -> rows(list)
          other -> {[], ["`rows:` is a list of rows, not #{inspect(other)}"]}
        end
      end

    {fields, marks, typed, field_problems} = row_fields(rows)

    plain_rows = Enum.map(rows, fn row -> Map.new(row, fn {k, v} -> {k, plain(v)} end) end)

    next_step =
      case for({f, :step} <- marks, do: f) do
        [] -> nil
        [field] -> field
        _ -> :many
      end

    step_problems =
      if next_step == :many, do: ["one field of a row is its next step: `step(…)` once"], else: []

    opts_old =
      Keyword.take(opts, @view_options) ++
        [returns: if(one, do: :one, else: :list)] ++
        if(args_types, do: [args: args_types], else: []) ++
        if(fields, do: [fields: fields], else: []) ++
        if(is_atom(next_step) and next_step not in [nil, :many],
          do: [next_step: next_step],
          else: []
        )

    story = %{
      args: args,
      rows: if(one, do: nil, else: plain_rows),
      row: if(one, do: List.first(plain_rows)),
      one: one,
      shows: rows != [],
      fields: fields,
      marks: marks,
      typed: typed,
      # The shape's problems count on the view's first line that shows a
      # row only: the other lines' values are checked against that shape.
      shape_problems: Enum.map(field_problems ++ step_problems, say)
    }

    {opts_old, story, old ++ unknown ++ both ++ Enum.map(args_problems ++ row_problems, say)}
  end

  defp view_args(nil), do: {nil, nil, []}

  defp view_args(args) do
    if Keyword.keyword?(args) and args != [] do
      {types, problems} =
        Enum.map_reduce(args, [], fn {name, written}, acc ->
          {markers, core} = peel(written)

          bad =
            for {m, _} <- markers,
                m != :typed,
                do: "args: #{name}: `#{m}(…)` doesn't go on an arg"

          {type, more} =
            case Keyword.fetch(markers, :typed) do
              {:ok, [type: type]} -> typed(name, type, plain(core))
              _ -> infer_field(name, core)
            end

          {{name, type}, acc ++ bad ++ Enum.map(more, &"args: #{&1}")}
        end)

      {Map.new(args, fn {k, v} -> {k, plain(v)} end), for({n, t} <- types, t != nil, do: {n, t}),
       problems}
    else
      {nil, nil, ["`args:` is the args' values (name: value), not #{inspect(args)}"]}
    end
  end

  # The rows written, each a keyword list of {field, written value}.
  defp rows(list) do
    Enum.map_reduce(list, [], fn
      row, acc when is_map(row) and not is_struct(row) ->
        {Map.to_list(row), acc}

      row, acc when is_list(row) ->
        if Keyword.keyword?(row),
          do: {row, acc},
          else: {[], acc ++ ["a row is field: value, …, not #{inspect(row)}"]}

      {:"$datumo", _, _, _} = row, acc ->
        {[], acc ++ ["a row is field: value, …, not a marker #{inspect(row)}"]}

      row, acc ->
        {[], acc ++ ["a row is field: value, …, not #{inspect(row)}"]}
    end)
  end

  # The fields of the rows shown, in order of first appearance, each with its
  # type (the first value that says one) and its marker.
  defp row_fields([]), do: {nil, [], [], []}

  defp row_fields(rows) do
    cells = for row <- rows, {field, written} <- row, do: {field, written}
    names = cells |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    Enum.reduce(names, {[], [], [], []}, fn name, {fields, marks, typed, problems} ->
      written = for {^name, w} <- cells, do: w
      peeled = Enum.map(written, &peel/1)
      markers = peeled |> Enum.flat_map(&elem(&1, 0)) |> Enum.uniq()

      bad =
        for {m, _} <- markers,
            m not in [:derived, :from, :step, :typed],
            do: "#{name}: `#{m}(…)` doesn't go on a row"

      mark =
        cond do
          Keyword.has_key?(markers, :step) -> :step
          (from = markers[:from]) != nil -> {:from, from}
          (d = markers[:derived]) != nil -> {:derived, Keyword.get(d, :from, [])}
          true -> nil
        end

      mark_problems =
        case mark do
          {:from, source} when not is_binary(source) ->
            [
              "#{name}: `from(v, \"Event.field\")` names the event's field, not #{inspect(source)}"
            ]

          {:derived, from} when not is_list(from) ->
            ["#{name}: `derived(v, from: [\"Event.field\", …])`, not #{inspect(from)}"]

          _ ->
            []
        end

      values = Enum.map(peeled, fn {_, core} -> plain(core) end)

      {type, type_problems} =
        case markers[:typed] do
          [type: type] ->
            Enum.reduce(values, {type, []}, fn v, {t, ps} ->
              {_, more} = typed(name, type, v)
              {t, ps ++ more}
            end)

          _ ->
            case values |> Enum.reject(&is_nil/1) |> Enum.map(&infer/1) |> Enum.uniq() do
              [] ->
                {nil, ["#{name}: only nil: write `typed(nil, :string)` (or the type) once"]}

              [{:ok, type}] ->
                {type, []}

              [{:error, why} | _] ->
                {nil, ["#{name}: #{why}"]}

              _ ->
                {nil, ["#{name}: its values aren't of one type across the rows"]}
            end
        end

      {fields ++ if(type, do: [{name, type}], else: []),
       marks ++ if(mark, do: [{name, mark}], else: []),
       typed ++ if(markers[:typed], do: [name], else: []),
       problems ++ bad ++ mark_problems ++ type_problems}
    end)
  end

  @doc """
  Whether a view's line carries a marker (the first line showing a row
  says them; the view's other lines show values only).
  """
  def view_marked?(%{marks: marks, typed: typed}), do: marks != [] or typed != []

  @doc """
  A to-do row on an automation's line (since 0.7.94): `todo "View", row:
  [...]`. `{row, problems}`: the row as a map, values only.
  """
  def read_todo_row(row) do
    cond do
      marker?(row) ->
        {nil, ["`todo …, row:` has values only: its fields' markers are the view's"]}

      is_map(row) and not is_struct(row) ->
        {row, []}

      is_list(row) and Keyword.keyword?(row) and row != [] ->
        {Map.new(row), []}

      true ->
        {nil, ["`todo …, row:` is the row the automation works (field: value, …)"]}
    end
  end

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
