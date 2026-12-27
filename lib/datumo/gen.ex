defmodule Datumo.Gen do
  @moduledoc """
  What the slice generators write (`mix datumo.gen.state_change`,
  `mix datumo.gen.state_view`, `mix datumo.gen.automation`): the slice's entry
  in the model and its files. Pure: a spec in, text out. The tasks read the
  app, check the spec against its model (`problems/2`) and write.

  Everything here is deterministic. What isn't (a decider's, a read model's
  or a processor's function bodies) is left as a leaf that raises
  `Datumo.NotWritten`, and the happy-path scenario is a guess from the fields,
  marked `draft: true` for a person to approve.

  The same templates are what `Datumo.Gen.Shape` compares the code with.
  """

  alias Datumo.Model

  @doc """
  A title as a module name: `"Lend book"` → `"LendBook"`, `"Añadir lote"` →
  `"AnadirLote"`.
  """
  def module_name(title) do
    title
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.split(~r/[^A-Za-z0-9]+/, trim: true)
    |> Enum.map_join(fn <<c::utf8, rest::binary>> -> String.upcase(<<c::utf8>>) <> rest end)
  end

  @doc """
  Parses a command or an event as the command line gives it:
  `"BookLent loan_id:string book_id:string:tag"` →
  `{:ok, %{name: "BookLent", fields: [loan_id: :string, book_id: :string], tags: [:book_id],
  generated: [], optional: []}}`.
  A type is the model's (`Datumo.Model`), `array:string` for `{:array, :string}`.
  After the type, marks: `:tag` (an event's tag), `:generated` (a command's
  field the server fills) and `:optional` (a command's field that may be left
  out), in any order.
  """
  def parse_element(string) do
    {names, tokens} =
      string |> String.split() |> Enum.split_with(&(not String.contains?(&1, ":")))

    with {:ok, name} <- element_name(names, string),
         {:ok, parsed} <- fields(tokens) do
      {:ok,
       %{
         name: name,
         fields: Enum.map(parsed, fn {field, type, _} -> {field, type} end),
         tags: for({field, _, marks} <- parsed, :tag in marks, do: field),
         generated: for({field, _, marks} <- parsed, :generated in marks, do: field),
         optional: for({field, _, marks} <- parsed, :optional in marks, do: field)
       }}
    end
  end

  defp element_name([name], string) do
    if Regex.match?(~r/^[A-Z][A-Za-z0-9]*$/, name),
      do: {:ok, name},
      else: {:error, "#{inspect(string)}: #{name} isn't a module name (BookLent)"}
  end

  defp element_name(_names, string),
    do:
      {:error, "#{inspect(string)}: one name, then fields as name:type (BookLent book_id:string)"}

  defp fields(tokens) do
    Enum.reduce_while(tokens, {:ok, []}, fn token, {:ok, acc} ->
      case field(token) do
        {:ok, field} -> {:cont, {:ok, acc ++ [field]}}
        error -> {:halt, error}
      end
    end)
  end

  defp field(token) do
    [name | type] = String.split(token, ":")
    {marks, type} = marks(Enum.reverse(type), [])

    cond do
      not Regex.match?(~r/^[a-z_][a-z0-9_]*$/, name) ->
        {:error, "#{token}: #{inspect(name)} isn't a field name"}

      type == [] ->
        {:error, "#{token}: a field is name:type (book_id:string)"}

      true ->
        try do
          {:ok, {String.to_atom(name), Model.field_type_from_name(Enum.join(type, ":")), marks}}
        rescue
          ArgumentError ->
            {:error,
             "#{token}: #{Enum.join(type, ":")} isn't a type; one of #{Enum.join(types(), ", ")}, or array:type"}
        end
    end
  end

  @marks %{"tag" => :tag, "generated" => :generated, "optional" => :optional}

  # The marks at the end of `name:type:mark…`, read from the end.
  defp marks([word | rest], acc) when is_map_key(@marks, word),
    do: marks(rest, [Map.fetch!(@marks, word) | acc])

  defp marks(reversed_type, acc), do: {Enum.uniq(acc), Enum.reverse(reversed_type)}

  defp types,
    do: ~w(string integer float boolean decimal date time utc_datetime naive_datetime map)

  @doc """
  A read model's shape from a generator's options (since 0.7.59): `returns`
  (`"list"` or `"one"`), `fields` and `args` (`"book_id:string
  title:string"`). `{:ok, shape}` (`nil` when none is given) or `{:error,
  message}`.
  """
  def parse_shape(returns, fields, args, next_step \\ nil) do
    with {:ok, returns} <- parse_returns(returns, fields, args),
         {:ok, fields} <- shape_fields(fields, "--fields"),
         {:ok, args} <- shape_fields(args, "--args"),
         {:ok, next_step} <- next_step(next_step, fields) do
      {:ok, returns && %{returns: returns, fields: fields, args: args, next_step: next_step}}
    end
  end

  # `--next-step field`: one of the fields, a string.
  defp next_step(nil, _fields), do: {:ok, nil}

  defp next_step(name, fields) do
    if Enum.any?(fields || [], fn {f, t} -> to_string(f) == name and t == :string end),
      do: {:ok, String.to_atom(name)},
      else: {:error, "--next-step #{name} is one of the --fields, of type string"}
  end

  defp parse_returns(nil, nil, nil), do: {:ok, nil}
  defp parse_returns(nil, _, _), do: {:error, "--fields and --args go with --returns list|one"}
  defp parse_returns("list", _, _), do: {:ok, :list}
  defp parse_returns("one", _, _), do: {:ok, :one}
  defp parse_returns(other, _, _), do: {:error, "--returns is list or one, not #{inspect(other)}"}

  defp shape_fields(nil, _flag), do: {:ok, nil}

  defp shape_fields(string, flag) do
    with {:ok, parsed} <- fields(String.split(string)) do
      if Enum.any?(parsed, fn {_, _, marks} -> marks != [] end),
        do: {:error, "#{flag}: a view's fields have no marks (:tag, :generated, :optional)"},
        else: {:ok, Enum.map(parsed, fn {f, t, _} -> {f, t} end)}
    end
  end

  @doc "A read model's shape as the options of its `read_model` line."
  def shape_opts(nil), do: ""

  def shape_opts(%{returns: returns, fields: fields, args: args} = shape) do
    ", returns: #{inspect(returns)}" <>
      if(fields, do: ", fields: #{fields(fields, :model)}", else: "") <>
      if(args, do: ", args: #{fields(args, :model)}", else: "") <>
      if(shape[:next_step], do: ", next_step: #{inspect(shape[:next_step])}", else: "")
  end

  ## Specs

  @doc """
  The spec of a state change. `opts`: `:app`, `:namespace` (`"Library"`),
  `:chapter`, `:command` and `:events` (parsed by `parse_element/1`),
  `:command_name`, `:access` and `:screen` (optional).
  """
  def state_change(title, opts) do
    base(:state_change, title, opts)
    |> with_decision(opts)
  end

  @doc """
  The spec of a state view. `opts`: `:app`, `:namespace`, `:chapter`,
  `:reads` (`[%{type:, module:, fields:}]`, `module` and `fields` `nil` when the
  model has none), `:read_model_name`, `:access` and `:screen` (optional).
  """
  def state_view(title, opts) do
    spec = base(:state_view, title, opts)

    %{
      spec
      | read_model: %{
          module: "#{spec.base}.ReadModel",
          name: Keyword.get(opts, :read_model_name),
          shape: Keyword.get(opts, :shape)
        },
        reads: Keyword.fetch!(opts, :reads)
    }
  end

  @doc """
  The spec of an automation. `opts`: a state change's, plus `:processor_name`
  and `:todo` (a state view's read model name, or `:none`).
  """
  def automation(title, opts) do
    spec = base(:automation, title, opts) |> with_decision(opts)

    %{
      spec
      | processor: %{
          module: "#{spec.base}.Processor",
          name: Keyword.fetch!(opts, :processor_name)
        },
        todo: Keyword.fetch!(opts, :todo),
        access: nil
    }
  end

  defp base(kind, title, opts) do
    namespace = Keyword.fetch!(opts, :namespace)
    slice = module_name(title)

    %{
      kind: kind,
      title: title,
      chapter: Keyword.fetch!(opts, :chapter),
      namespace: namespace,
      base: "#{namespace}.Slices.#{slice}",
      folder: "lib/#{Keyword.fetch!(opts, :app)}/slices/#{Macro.underscore(slice)}",
      access: Keyword.get(opts, :access),
      screen: Keyword.get(opts, :screen),
      by: Keyword.get(opts, :by, []),
      command: nil,
      events: [],
      decider: nil,
      read_model: nil,
      reads: [],
      processor: nil,
      todo: nil,
      scenarios: "#{namespace}.Slices.#{slice}.Scenarios"
    }
  end

  defp with_decision(spec, opts) do
    command = Keyword.fetch!(opts, :command)

    %{
      spec
      | command: %{
          module: "#{spec.base}.#{command.name}",
          name: Keyword.get(opts, :command_name),
          fields: command.fields,
          generated: Map.get(command, :generated, []),
          optional: Map.get(command, :optional, [])
        },
        events:
          for event <- Keyword.fetch!(opts, :events) do
            %{
              module: "#{spec.base}.#{event.name}",
              type: event.name,
              fields: event.fields,
              tags: event.tags
            }
          end,
        decider: "#{spec.base}.Decider"
    }
  end

  @doc """
  What stops the spec against the model as it is: a slice name taken (or
  retired), an event type the model already knows, a module that exists, an
  event a view reads that the model doesn't know, a to-do list that isn't a
  view. `exists?` says whether a module or a file exists.
  """
  def problems(spec, %Model{} = model, exists? \\ &default_exists?/1) do
    slices = Model.all_slices(model)

    taken =
      for {chapter, s} <- slices, s.name == spec.title do
        if s.status == :retired,
          do:
            "slice #{inspect(spec.title)} is retired in chapter #{inspect(chapter)}; a retired name isn't reused",
          else: "slice #{inspect(spec.title)} exists, in chapter #{inspect(chapter)}"
      end

    known = known_types(model)
    contract = contract(model)

    types =
      for event <- spec.events,
          MapSet.member?(known, event.type),
          problem <-
            (case contract[event.type] do
               nil ->
                 [
                   "the event type #{event.type} exists in the model; produce it with `produces`, or name the new one differently"
                 ]

               declared ->
                 adoption_problems(event, declared)
             end),
          do: problem

    names = Enum.map(spec.events, & &1.type)

    twice =
      for type <- Enum.uniq(names -- Enum.uniq(names)), do: "the event #{type} is given twice"

    reads =
      for %{type: type} <- spec.reads,
          not MapSet.member?(known, type),
          do: "the view reads #{type}, which no slice of the model produces"

    views =
      for {_, %{type: :state_view, read_model: %{name: name}, status: status}} <- slices,
          status != :retired,
          do: name

    todo =
      if spec.kind == :automation and spec.todo != :none and spec.todo not in views,
        do: ["the to-do list #{inspect(spec.todo)} isn't a state view of the model"],
        else: []

    kept = kept_files(spec, model)

    existing =
      for {path, _} <- files(spec),
          path not in kept,
          exists?.(path),
          do: "#{path} exists"

    taken ++ types ++ twice ++ reads ++ todo ++ existing
  end

  defp default_exists?(path), do: File.exists?(path)

  @doc false
  def known_types(model) do
    MapSet.new(
      for({_, s} <- Model.all_slices(model), e <- s.produces, do: e.name) ++
        model.produced_elsewhere ++
        Enum.map(model.retired, & &1.type) ++
        for({_, e} <- Model.contract_events(model), do: e.name)
    )
  end

  @doc false
  # The model's events no slice produces yet (`event` in a chapter), by type.
  def contract(model), do: Map.new(Model.contract_events(model), fn {_, e} -> {e.name, e} end)

  @doc """
  The events of the spec the slice takes over from the contract: the types
  in a chapter of the model, no slice producing them yet.
  """
  def adopted(spec, model) do
    contract = contract(model)
    for event <- spec.events, Map.has_key?(contract, event.type), do: event.type
  end

  @doc """
  The spec with each event it takes over from the contract marked
  `adopted: true` when its module is a file (a line with `fields:`): its
  line names it in full. A contract event the model derives (a line with
  values, since 0.7.101) becomes the slice's short line.
  """
  def adopt(spec, model) do
    contract = contract(model)

    events =
      for e <- spec.events do
        adopted? =
          case contract[e.type] do
            nil -> false
            %{story: story} -> story == nil
          end

        Map.put(e, :adopted, adopted?)
      end

    %{spec | events: events}
  end

  # A slice takes over an event of the contract as declared: the same module
  # (the declaration names the slice's folder), fields and tags.
  defp adoption_problems(event, %Model.Element{} = declared) do
    say = &"the event #{event.type} is in the contract (`event` in a chapter) #{&1}"
    module = declared.module && inspect(declared.module)

    tags =
      case Datumo.Event.Any.tag_paths(event.tags) do
        {:ok, paths} -> paths |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort()
        :error -> nil
      end

    if(module != nil and module != event.module,
      do: [say.("as #{module}; this slice would make it #{event.module}")],
      else: []
    ) ++
      if(declared.fields != nil and declared.fields != event.fields,
        do: [
          say.(
            "with the fields #{inspect(declared.fields)}, not #{inspect(event.fields)}; " <>
              "change the contract first (mix datumo.gen.event --chapter …)"
          )
        ],
        else: []
      ) ++
      if(declared.tags != nil and declared.tags != tags,
        do: [say.("with the tags #{inspect(declared.tags)}, not #{inspect(tags)}")],
        else: []
      )
  end

  # The files of an adopted event whose module the contract already wrote.
  defp kept_files(spec, model) do
    contract = contract(model)

    for e <- spec.events,
        %Model.Element{module: m} <- [contract[e.type]],
        m != nil,
        do: file(spec, e.module)
  end

  ## Files

  @doc "The slice's files, `{path, source}`, sources unformatted."
  def files(%{form: :files} = spec) do
    command =
      if spec.command,
        do: [{file(spec, spec.command.module), command_source(spec.command)}],
        else: []

    events = for e <- spec.events, do: {file(spec, e.module), event_source(e)}

    decider =
      if spec.decider, do: [{file(spec, spec.decider), decider_source(spec)}], else: []

    read_model =
      if spec.read_model,
        do: [{file(spec, spec.read_model.module), read_model_source(spec)}],
        else: []

    processor =
      if spec.processor,
        do: [{file(spec, spec.processor.module), processor_source(spec)}],
        else: []

    command ++
      events ++
      decider ++
      read_model ++ processor ++ [{file(spec, spec.scenarios), scenarios_source(spec)}]
  end

  def files(spec) do
    # The command and the events are the model's, from their lines (since
    # 0.7.95, `Datumo.Model.Derive`): no file. A field the server fills is
    # the slice's Input leaf until its line says a source.
    input =
      if spec.command && (spec.command[:generated] || []) != [],
        do: [{file(spec, "#{spec.base}.Input"), input_source(spec)}],
        else: []

    decider =
      if spec.decider, do: [{file(spec, spec.decider), decider_source(spec)}], else: []

    read_model =
      if spec.read_model,
        do: [{file(spec, spec.read_model.module), read_model_source(spec)}],
        else: []

    processor =
      if spec.processor,
        do: [{file(spec, spec.processor.module), processor_source(spec)}],
        else: []

    input ++ decider ++ read_model ++ processor
  end

  @doc false
  def input_source(spec) do
    """
    defmodule #{spec.base}.Input do
      @moduledoc false
      # The values the server fills for #{spec.title} that the line can't
      # source (`generated(v)`): write them here, or say `generated(v, :id)`,
      # `generated(v, :now)` or `generated(v, actor: :field)` on the line.

      def generated(field, _actor),
        do: raise(Datumo.NotWritten, "#{last(spec.command.module)}: generated/2 for \#{field}")
    end
    """
  end

  defp file(spec, module) do
    "#{spec.folder}/#{module |> String.split(".") |> List.last() |> Macro.underscore()}.ex"
  end

  @doc false
  def command_source(%{module: module, fields: fields} = command) do
    generated = Map.get(command, :generated) || []
    optional = Map.get(command, :optional) || []

    opts =
      [generated: generated, optional: optional]
      |> Enum.reject(fn {_, names} -> names == [] end)
      |> Enum.map_join(fn {key, names} -> ", #{key}: #{inspect(names)}" end)

    leaf =
      if generated == [],
        do: "",
        else: """

          # The fields the server fills, whoever calls (`Datumo.Entry`).
          def generated(_actor),
            do: raise(Datumo.NotWritten, "#{last(module)}: generated/1, #{Enum.join(generated, ", ")}")
        """

    """
    defmodule #{module} do
      use Datumo.Command#{opts}

      embedded_schema do
    #{Enum.map_join(fields, "\n", fn {name, type} -> "    field :#{name}, #{inspect(type)}" end)}
      end
    #{leaf}end
    """
  end

  @doc false
  def event_source(%{module: module, type: type, fields: fields} = event) do
    tags = Map.get(event, :tag_terms) || Map.get(event, :tags, [])
    derive = Datumo.Gen.Edit.derive_opts(tags, Map.get(event, :personal, []))

    """
    defmodule #{module} do
      @derive {Datumo.Event, type: #{inspect(type)}#{derive}}
      defstruct #{inspect(Enum.map(fields, &elem(&1, 0)))}
    end
    """
  end

  @doc false
  def decider_source(spec) do
    command = last(spec.command.module)

    """
    defmodule #{spec.decider} do
      use Datumo.StateChange

      alias #{spec.command.module}

      @impl true
      def query(%#{command}{} = _command),
        do: raise(Datumo.NotWritten, "#{spec.title}: query/1, the events this decision reads")

      @impl true
      def initial_state,
        do: raise(Datumo.NotWritten, "#{spec.title}: initial_state/0")

      @impl true
    #{apply_events(spec.title, Enum.map(spec.events, & &1.type))}

      @impl true
      def execute(%#{command}{} = _command, _state),
        do: raise(Datumo.NotWritten, "#{spec.title}: execute/2, the decision")
    end
    """
  end

  @doc false
  def read_model_source(spec) do
    """
    defmodule #{spec.read_model.module} do
    #{read_model_head(spec)}

      @impl true
      def initial_state,
        do: raise(Datumo.NotWritten, "#{spec.title}: initial_state/0")

      @impl true
    #{apply_events(spec.title, Enum.map(spec.reads, & &1.type))}
    end
    """
  end

  defp read_model_head(%{form: :files} = spec) do
    """
      @behaviour Datumo.StateView

      @impl true
      def query(_args),
        do: raise(Datumo.NotWritten, "#{spec.title}: query/1, the events this view reads")
    """
  end

  defp read_model_head(_spec) do
    """
      # query/1 reads what the view's steps say they read (the model's).
      use Datumo.StateView
    """
  end

  defp apply_events(title, types) do
    clauses =
      for type <- types do
        """
          def apply_event(_state, %{"event_type" => #{inspect(type)}}),
            do: raise(Datumo.NotWritten, "#{title}: apply_event/2 for #{type}")
        """
      end

    Enum.join(clauses, "\n") <> "\n  def apply_event(state, _event), do: state"
  end

  @doc false
  def processor_source(spec) do
    row =
      if spec.todo == :none,
        do: "the command it sends when the app starts",
        else: "the command for one row of #{spec.todo}"

    """
    defmodule #{spec.processor.module} do
      use Datumo.Processor

      @impl true
      def work(_row),
        do: raise(Datumo.NotWritten, "#{spec.title}: work/1, #{row}")
    end
    """
  end

  ## The happy path, a draft

  @doc false
  def scenarios_source(spec) do
    modules =
      [spec.command && spec.command.module] ++
        Enum.map(spec.events, & &1.module) ++
        for(%{module: m} <- spec.reads, m != nil, do: m)

    aliases =
      modules |> Enum.reject(&is_nil/1) |> Enum.uniq() |> Enum.map_join("\n", &"  alias #{&1}")

    """
    defmodule #{spec.scenarios} do
      use Datumo.Model.Scenarios, slice: #{inspect(spec.title)}

    #{aliases}

      # Generated: the happy path, guessed from the fields. Make it true: the
      # values, the events it's given, what it expects. Add the failure cases.
      # Then take `draft: true` out: `mix datumo.done` fails while it's there.
      scenario "Happy path", draft: true do
    #{scenario_body(spec)}
      end
    end
    """
  end

  defp scenario_body(%{kind: :state_view} = spec) do
    given =
      for read <- spec.reads do
        case read do
          %{module: nil, type: type} ->
            "%{type: #{inspect(type)}, data: %{}, tags: []}"

          %{module: module, fields: fields} ->
            "%#{last(module)}{#{values(fields || [], :value)}}"
        end
      end

    """
        given [#{Enum.join(given, ", ")}]
        read nil
        expect :write_the_view_this_given_makes
    """
  end

  defp scenario_body(spec) do
    events =
      for e <- spec.events, do: "%#{last(e.module)}{#{values(e.fields, :pattern)}}"

    """
        given []
        decide %#{last(spec.command.module)}{#{values(spec.command.fields, :value)}}
        expect {:ok, [#{Enum.join(events, ", ")}]}
    """
  end

  @doc false
  def example_values(fields, side), do: values(fields, side)

  @doc false
  # A field's example value as source, for a line (since 0.7.95).
  def example_value(name, type), do: example(name, type, :value)

  defp values(fields, side) do
    fields
    |> Enum.map(fn {name, type} -> {name, example(name, type, side)} end)
    |> Enum.reject(fn {_, value} -> is_nil(value) end)
    |> Enum.map_join(", ", fn {name, value} -> "#{name}: #{value}" end)
  end

  # A field's example value, from its name and type, the same in the command
  # and the events it lands in. `:pattern` is what `expect` can match: a
  # decimal can't be written as a pattern, so it's left out there.
  defp example(name, :string, _side), do: inspect("#{name}-1")
  defp example(_name, :integer, _side), do: "1"
  defp example(_name, :float, _side), do: "1.0"
  defp example(_name, :boolean, _side), do: "true"
  defp example(_name, :decimal, :value), do: ~s|Decimal.new("1")|
  defp example(_name, :decimal, :pattern), do: nil
  defp example(_name, :date, _side), do: "~D[2026-01-01]"
  defp example(_name, :time, _side), do: "~T[09:00:00]"
  defp example(_name, :utc_datetime, _side), do: "~U[2026-01-01 09:00:00Z]"
  defp example(_name, :naive_datetime, _side), do: "~N[2026-01-01 09:00:00]"
  defp example(_name, :map, _side), do: "%{}"

  defp example(name, {:array, type}, side) do
    case example(name, type, side) do
      nil -> nil
      value -> "[#{value}]"
    end
  end

  defp last(module), do: module |> String.split(".") |> List.last()

  ## The model

  # What the view's step says it reads: all its events, or (placed with
  # `--after`/`--before`, since 0.7.97) those told above it.
  defp step_reads(spec), do: Map.get(spec, :step_reads) || spec.reads

  @doc """
  The slice's entry in the model. `prefix` is how the model names the app's
  slices: `"Slices."` when it has `alias App.Slices`, the full namespace
  otherwise.
  """
  def model_entry(spec, prefix) do
    derived = Map.get(spec, :derived, false)

    slices = "#{spec.namespace}.Slices."

    name = fn module ->
      if String.starts_with?(module, slices),
        do: prefix <> String.replace_prefix(module, slices, ""),
        else: module
    end

    lines =
      case spec.kind do
        :state_view ->
          if spec[:form] == :files,
            do: [
              "read_model #{name.(spec.read_model.module)}#{opt_name(spec.read_model.name)}" <>
                shape_opts(spec.read_model[:shape]),
              "reads [#{Enum.map_join(step_reads(spec), ", ", &read_ref(&1, name))}]"
            ],
            else: [
              "reads [#{Enum.map_join(step_reads(spec), ", ", &read_ref(&1, name))}]",
              "read_model #{name.(spec.read_model.module)}#{opt_name(spec.read_model.name)}" <>
                rows_opts(spec.read_model[:shape])
            ]

        :automation ->
          [
            "processor #{name.(spec.processor.module)}, name: #{inspect(spec.processor.name)}",
            "todo #{inspect(spec.todo)}"
          ] ++ decision_lines(spec, name, derived)

        :state_change ->
          decision_lines(spec, name, derived)
      end

    # Since 0.7.95 no scenarios file is written: the story is the happy
    # path, and the scenarios by the title are found when there are some.
    lines =
      lines ++
        if(derived or spec[:form] != :files,
          do: [],
          else: ["scenarios #{name.(spec.scenarios)}"]
        ) ++
        by_line(spec[:by] || []) ++
        if(spec.access, do: ["access #{inspect(spec.access)}"], else: [])

    # The screen (since 0.7.102) where the convention tells it: first in a
    # state change (screen → command → events), last in a view (events →
    # read model → screen).
    lines =
      case {spec[:screen], spec.kind} do
        {nil, _} -> lines
        {screen, :state_change} -> ["screen #{inspect(screen)}" | lines]
        {screen, :state_view} -> lines ++ ["screen #{inspect(screen)}"]
        _ -> lines
      end

    """
    #{spec.kind} #{inspect(spec.title)} do
    #{Enum.join(lines, "\n")}
    end
    """
  end

  # `by "Bo"`, or `by ["Bo", "Dee"]` for a view several people share.
  defp by_line([]), do: []
  defp by_line([person]), do: ["by #{inspect(person)}"]
  defp by_line(people), do: ["by #{inspect(people)}"]

  @doc false
  def by_option([]), do: ""
  def by_option([person]), do: ", by: #{inspect(person)}"
  def by_option(people), do: ", by: #{inspect(people)}"

  @doc """
  Whether `model` is a screen model (since 0.7.102): every step a person
  sees (a state change or view of the app's own with `access`) names its
  screen. A model with no such step yet (a new app) is one. The generators
  default a new step's screen to its title only in a screen model: in a
  model whose steps don't name screens, one `screen` line would switch
  datumo_live to screen pages and every other step would lose its page.
  """
  def screen_model?(%Model{} = model) do
    Enum.all?(Model.slices(model), fn {_, s} ->
      s.type not in [:state_change, :state_view] or s.pack != nil or s.access == nil or
        s.screen != nil
    end)
  end

  @doc """
  The chapter `given` names (since 0.7.103): `{:ok, name}` for a chapter's
  exact name, or else the one chapter whose name starts with it (`"3"` for
  `"3 · Returns"`); `{:error, message}` when several do; `{:new, given}`
  when none does (a generator then adds the chapter at the model's end).
  """
  def chapter_named(%Model{} = model, given) when is_binary(given) do
    names = Enum.map(model.chapters, & &1.name)

    cond do
      given in names ->
        {:ok, given}

      String.trim(given) == "" ->
        {:error, "--chapter takes a chapter's name"}

      true ->
        case Enum.filter(names, &String.starts_with?(&1, given)) do
          [name] ->
            {:ok, name}

          [] ->
            {:new, given}

          several ->
            {:error,
             "#{inspect(given)} starts several chapters' names: " <>
               Enum.map_join(several, ", ", &inspect/1) <> "; give more of the name"}
        end
    end
  end

  @doc """
  Whether the slice's decider and scenarios are the ones its title gives
  under `model` (`Datumo.Model.derived_module/3`, since 0.7.87): then the
  model's entry leaves both lines out.
  """
  def derived?(spec, model) do
    inspect(Model.derived_module(model, spec.title, "Scenarios")) == spec.scenarios and
      (spec.decider == nil or
         inspect(Model.derived_module(model, spec.title, "Decider")) == spec.decider)
  end

  defp read_ref(%{module: nil, type: type}, _name), do: inspect(type)

  defp read_ref(%{module: module}, name), do: name.(module)

  # The command and its events with example values, by their short names
  # (since 0.7.95): the model derives their modules. An event taken over
  # from the contract keeps its module, named in full.
  defp decision_lines(%{form: :files} = spec, name, derived) do
    command = spec.command

    [
      "command #{name.(command.module)}#{opt_name(command.name)}, fields: #{fields(command.fields, :model)}" <>
        marks_opts(command)
    ] ++
      if(derived, do: [], else: ["decider #{name.(spec.decider)}"]) ++
      for e <- spec.events do
        "event #{name.(e.module)}, fields: #{fields(e.fields, :model)}, tags: #{inspect(e.tags)}"
      end
  end

  defp decision_lines(spec, name, derived) do
    command = spec.command

    mark = fn field, value ->
      cond do
        field in (command[:generated] || []) -> "generated(#{value})"
        field in (command[:optional] || []) -> "optional(#{value})"
        true -> value
      end
    end

    [
      "command #{last(command.module)}" <> line_values(command.fields, mark)
    ] ++
      if(derived, do: [], else: ["decider #{name.(spec.decider)}"]) ++
      for e <- spec.events do
        ref = if e[:adopted], do: name.(e.module), else: last(e.module)
        tag = fn field, value -> if field in e.tags, do: "tag(#{value})", else: value end
        "event #{ref}" <> line_values(e.fields, tag)
      end
  end

  defp line_values(fields, mark) do
    for {field, type} <- fields,
        value = example(field, type, :value),
        into: "",
        do: ", #{field}: #{mark.(field, value)}"
  end

  # A view's shape as its line's example row (since 0.7.95).
  defp rows_opts(nil), do: ""

  defp rows_opts(%{returns: returns, fields: fields, args: args}) do
    row = "[" <> String.trim_leading(line_values(fields || [], fn _, v -> v end), ", ") <> "]"

    rows =
      case returns do
        :one -> ", row: #{row}"
        _ -> ", rows: [#{row}]"
      end

    args =
      if args in [nil, []],
        do: "",
        else: ", args: [" <> String.trim_leading(line_values(args, fn _, v -> v end), ", ") <> "]"

    args <> rows
  end

  defp fields(fields, :model),
    do: "[#{Enum.map_join(fields, ", ", fn {n, t} -> "#{n}: #{inspect(t)}" end)}]"

  defp marks_opts(command) do
    for key <- [:generated, :optional],
        (names = Map.get(command, key) || []) != [],
        into: "",
        do: ", #{key}: #{inspect(names)}"
  end

  defp opt_name(nil), do: ""
  defp opt_name(name), do: ", name: #{inspect(name)}"

  @doc """
  The model's source with the slice added at the end of its chapter, or in a
  new chapter at the end of the model. Text is inserted, not rewritten:
  comments and the rest of the file stay as they are.
  """
  def insert(source, chapter, entry) do
    with {:ok, ast} <- Code.string_to_quoted(source, token_metadata: true, columns: true) do
      lines = String.split(source, "\n")

      case chapter_end(ast, chapter) do
        {:ok, line} ->
          {:ok, insert_at(lines, line, "\n" <> entry)}

        :error ->
          case module_end(ast) do
            {:ok, line} ->
              {:ok, insert_at(lines, line, "\nchapter #{inspect(chapter)} do\n#{entry}end\n")}

            :error ->
              {:error, "the model has no `defmodule … do … end` to add a chapter to"}
          end
      end
    else
      {:error, {meta, message, token}} ->
        {:error, "the model doesn't parse (line #{meta[:line]}): #{message}#{token}"}
    end
  end

  @doc """
  The model's source with `entry` placed in `chapter` (since 0.7.97): at its
  end (`nil`), before the step `title` (`{:before, title}`), or right after
  it (`{:after, title}`).
  """
  def place(source, chapter, entry, nil), do: insert(source, chapter, entry)

  def place(source, chapter, entry, {:before, title}),
    do: insert_before(source, chapter, title, entry)

  def place(source, chapter, entry, {:after, title}),
    do: insert_after(source, chapter, title, entry)

  @doc """
  The model's source with `entry` on the line after the step `title` (a
  slice or a repeat) of the chapter `chapter` (since 0.7.97).
  """
  def insert_after(source, chapter, title, entry) do
    with {:ok, line} <- step_line(source, chapter, title, :last) do
      {:ok, insert_at(String.split(source, "\n"), line + 1, "\n" <> entry)}
    end
  end

  @doc """
  The model's source with `entry` on the line before the step `title` (a
  slice or a repeat) of the chapter `chapter`.
  """
  def insert_before(source, chapter, title, entry) do
    with {:ok, line} <- step_line(source, chapter, title, :first) do
      {:ok, insert_at(String.split(source, "\n"), line, entry <> "\n")}
    end
  end

  # The first or last line of the step `title` in `chapter`.
  defp step_line(source, chapter, title, which) do
    with {:ok, ast} <- Code.string_to_quoted(source, token_metadata: true, columns: true) do
      line = fn meta ->
        case which do
          :first -> meta[:line]
          :last -> (meta[:end] || meta[:end_of_expression] || meta)[:line]
        end
      end

      {_, found} =
        Macro.prewalk(ast, :error, fn
          {:chapter, _, [^chapter, [{:do, body} | _]]} = node, :error ->
            at =
              Enum.find_value(List.wrap(steps_of(body)), fn
                {kind, meta, [^title | _]}
                when kind in [:state_change, :state_view, :automation] ->
                  line.(meta)

                {:repeats, meta, [_, [{:as, ^title} | _] | _]} ->
                  line.(meta)

                _ ->
                  nil
              end)

            {node, if(at, do: {:ok, at}, else: {:error, :no_step})}

          node, acc ->
            {node, acc}
        end)

      case found do
        {:ok, line} -> {:ok, line}
        {:error, :no_step} -> {:error, "no step #{inspect(title)} in chapter #{inspect(chapter)}"}
        :error -> {:error, "no chapter #{inspect(chapter)} in the model"}
      end
    else
      {:error, {meta, message, token}} ->
        {:error, "the model doesn't parse (line #{meta[:line]}): #{message}#{token}"}
    end
  end

  defp steps_of({:__block__, _, list}), do: list
  defp steps_of(one), do: [one]

  defp insert_at(lines, line, text) do
    {before, rest} = Enum.split(lines, line - 1)
    Enum.join(before ++ [String.trim_trailing(text)] ++ rest, "\n")
  end

  defp chapter_end(ast, chapter) do
    {_, found} =
      Macro.prewalk(ast, :error, fn
        {:chapter, meta, [^chapter, [{:do, _} | _]]} = node, :error ->
          {node, {:ok, meta[:end][:line]}}

        node, acc ->
          {node, acc}
      end)

    found
  end

  defp module_end({:defmodule, meta, _}), do: {:ok, meta[:end][:line]}
  defp module_end({:__block__, _, [first | _]}), do: module_end(first)
  defp module_end(_ast), do: :error

  @doc """
  How the model names the app's slices: `"Slices."` when it has `alias
  App.Slices`, the full namespace otherwise.
  """
  def prefix(source, namespace) do
    if Regex.match?(~r/^\s*alias #{Regex.escape(namespace)}\.Slices\s*$/m, source),
      do: "Slices.",
      else: "#{namespace}.Slices."
  end
end
