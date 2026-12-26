defmodule Datumo.Model.Derive do
  @moduledoc """
  The command and event modules the model derives from its lines (since
  0.7.95): no file, the line is the module.

      state_change "Open course" do
        command OpenCourse, course_id: generated("c1", :id), title: "Elixir 101", capacity: 2
        event CourseOpened, course_id: tag("c1"), title: "Elixir 101", capacity: 2
      end

  A short name (one segment, not an alias) is the module by the slice's
  namespace (`Datumo.Model.derived_module/3`): `Courses.Slices.OpenCourse.OpenCourse`.
  It's defined while the model compiles, from the line's values and
  markers, as the generators would write it (`source/4`):

    * a command: `use Datumo.Command` with its `generated:`, `optional:`,
      `one_of:` and `input:`, an `embedded_schema` with the inferred types,
      and `generated/1` from the line's sources (`Datumo.Command.generated/2`);
    * an event: a struct with `@derive {Datumo.Event, type:, tags:, personal:}`.

  `own(OpenCourse)` says the module is the app's, written by hand at that
  name (`mix datumo.eject` writes it from the line); the model checks it
  against the line. A name of several segments (`Slices.OpenCourse.OpenCourse`)
  is the form of before: the app's module, checked the same way
  (`Datumo.Rules.DerivedModules` lists them).

  `mix datumo.inspect "Open course"` prints what the model derives.
  """

  alias Datumo.Model.Line

  @doc false
  # At compile time: how a line names its module. `{short, :derived}`,
  # `{short, :own}` or `{ast, nil}` (the old form).
  def name({:own, _, [{:__aliases__, _, [short]}]}, _caller) when is_atom(short),
    do: {short, :own}

  def name({:own, _, [other]}, _caller),
    do:
      raise(
        ArgumentError,
        "own(…) takes the module's short name (own(OpenCourse)), not #{Macro.to_string(other)}"
      )

  def name({:__aliases__, _, [short]} = ast, caller) when is_atom(short) do
    if Macro.expand(ast, caller) == Module.concat([short]),
      do: {short, :derived},
      else: {ast, nil}
  end

  def name(ast, _caller), do: {ast, nil}

  @doc """
  The module's source, as the model derives it from the line: `kind` is
  `:command` or `:event`, `opts` the line's values (with markers), `input`
  the slice's `Input` module and whether the slice `validates_input`.
  `{:ok, source}`, or `{:error, problems}` when the line doesn't read.
  """
  def source(kind, module, opts, {input, validates?}) do
    case Line.read(kind, module, opts) do
      {read, story, []} -> {:ok, source_of(kind, module, read, story, {input, validates?})}
      {_read, _story, problems} -> {:error, problems}
    end
  end

  defp source_of(:command, module, read, story, {input, validates?}) do
    fields = read[:fields]
    types = Map.new(fields)

    use_opts =
      [
        generated: read[:generated],
        optional: read[:optional],
        one_of: read[:one_of] || []
      ]
      |> Enum.reject(fn {_, list} -> list in [nil, []] end)
      |> Enum.map_join(fn {key, list} -> ", #{key}: #{inspect(list)}" end)

    use_opts = if validates?, do: use_opts <> ", input: #{inspect(input)}", else: use_opts

    sources =
      for {field, source} <- story.sources do
        case source do
          :id -> {field, :id}
          :now -> {field, {:now, types[field]}}
          {:actor, key} -> {field, {:actor, key}}
          :leaf -> {field, {:leaf, input}}
        end
      end

    generated =
      if sources == [],
        do: "",
        else: """

          # The fields the server fills, whoever calls (`Datumo.Entry`).
          def generated(actor),
            do: Datumo.Command.generated(actor, #{inspect(sources)})
        """

    """
    defmodule #{inspect(module)} do
      use Datumo.Command#{use_opts}

      embedded_schema do
    #{Enum.map_join(fields, "\n", fn {name, type} -> "    field #{inspect(name)}, #{inspect(type)}" end)}
      end
    #{generated}end
    """
  end

  defp source_of(:event, module, read, _story, _input) do
    type = module |> Module.split() |> List.last()
    tags = read[:tags] || []
    personal = read |> Keyword.get(:personal, []) |> Keyword.keys()

    derive =
      if(tags == [], do: "", else: ", tags: #{inspect(tags)}") <>
        if personal == [], do: "", else: ", personal: #{inspect(personal)}"

    """
    defmodule #{inspect(module)} do
      @derive {Datumo.Event, type: #{inspect(type)}#{derive}}
      defstruct #{inspect(Keyword.keys(read[:fields]))}
    end
    """
  end

  @doc """
  The source of a slice's command or event as the model derives it, from
  the compiled model (`mix datumo.inspect`, `mix datumo.eject`).
  """
  def element_source(%Datumo.Model.Slice{} = slice, %Datumo.Model.Element{} = e, kind) do
    input = {slice.input || input_module(e.module), slice.input != nil}
    story = e.story || %{sources: []}

    read =
      case kind do
        :command ->
          [
            fields: e.fields || [],
            generated: e.generated || [],
            optional: e.optional || [],
            one_of: e.one_of || []
          ]

        :event ->
          paths = Module.concat(Datumo.Event, e.module).spec().paths

          [
            fields: e.fields || [],
            tags: Datumo.Event.Any.derive_tags(paths),
            personal: e.personal || []
          ]
      end

    source_of(kind, e.module, read, story, input)
  end

  @doc "The `Input` module of the slice a derived module is in."
  def input_module(module),
    do: module |> Module.split() |> Enum.drop(-1) |> Kernel.++(["Input"]) |> Module.concat()

  @doc false
  # While the model compiles: defines the derived module of a line. A line
  # that doesn't read defines nothing; the model reports its problems.
  def define(kind, module, opts, input, env) do
    with {:ok, source} <- source(kind, module, opts, input) do
      {:defmodule, _, [_name, [do: body]]} = Code.string_to_quoted!(source)
      Module.create(module, body, Macro.Env.location(env))
    end

    :ok
  end
end
