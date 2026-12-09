defmodule Datumo.Model do
  @moduledoc """
  The app's event model, declared in code and checked when it compiles.

      defmodule Library.Model do
        use Datumo.Model, name: "Lending library"

        alias Library.Slices.{AddBook, Catalogue, LendBook}

        chapter "Lending library" do
          state_change "Lend book" do
            command LendBook.LendBook
            decider LendBook.Decider
            produces LendBook.BookLent
          end

          state_view "Catalogue" do
            read_model Catalogue.ReadModel
            reads [AddBook.BookAdded, LendBook.BookLent]
          end

          automation "Send reminder" do
            processor SendReminder.Processor, name: "Reminder sender"
            todo "Overdue loans to remind"
            command SendReminder.SendReminder
            decider SendReminder.Decider
            produces SendReminder.ReminderSent
          end
        end
      end

  The three slice kinds are the board's: a **state change** (a command, its
  decider, the events it produces), a **state view** (a read model and the
  events it reads) and an **automation** (a processor that works a read
  model's to-do list and issues a command). Names are the board's titles: a
  slice's name, a command's (the module's last segment unless `name:` says
  otherwise), an event's (its `Datumo.Event` type), a read model's (the slice's
  name unless `name:`), a processor's (`name:`).

  When the module compiles, every slice is checked:

    * each module exists and is what its place says: a decider uses
      `Datumo.StateChange`, a read model `Datumo.StateView`, an event derives
      `Datumo.Event`, a command is a struct;
    * each slice has the parts its kind needs;
    * slice names are unique;
    * every event a view reads is produced by some slice of the model, or is
      listed in `produced_elsewhere` (events from slices not modelled yet: the
      list should only shrink);
    * an automation's `todo` names a state view of the model, or is `:none`
      for one the system starts with no to-do list (a seeder that runs when
      the app boots). Leaving `todo` out is an error: `:none` is said, not
      forgotten;
    * a processor runs one automation: two automations naming the same
      processor module is an error. A processor that picks which of several
      commands to send is judging, and judging is a decider's: the remodel is
      one command whose decider chooses between outcome events;
    * a slice's scenarios (`scenarios Module`, see `Datumo.Model.Scenarios`)
      fit the slice: a view's `read`, the others `decide` the slice's command,
      `expect` names events the slice produces, `given` events some slice
      produces (or `produced_elsewhere`), each name once;
    * each `replaced` entry names an event no slice produces any more, the
      events that took its place (produced by the model, or themselves
      replaced), and why: `:fields`, `:tags` or `:meaning`.

  ## The entry point

  Declared with a store and an identity, the model is how the app runs its
  slices from outside them:

      use Datumo.Model,
        name: "Lending library",
        store: {Library.Application, :fact_db, []},
        identity: Library.Identity

      Library.Model.execute("Lend book", params, member)
      Library.Model.read("Catalogue", args, member)

  Each slice says who may call it with `access` (`access :member`,
  `access :public`); a slice without `access` can't be called this way. See
  `Datumo.Entry` and `Datumo.Identity`.

  Every problem is reported at once, with its chapter and slice, as a
  `CompileError`: a model that breaks them doesn't compile.

  The model is data: `Library.Model.__datumo_model__/0` returns a
  `%Datumo.Model{}`, `to_map/1` and `from_map/1` turn it into JSON's shape and
  back, `mix datumo.model` prints it, and `diff/2` compares it with a
  **reference model**: the same JSON, written by whatever translates a modelling
  tool's board into Datumo's model (the build kit does it for eventmodelers.ai).
  Datumo knows only its own model; `mix datumo.validate` and the
  `:reference_model` rule compare the code with that reference.
  """

  defstruct name: nil, chapters: [], produced_elsewhere: [], replaced: []

  @type t :: %__MODULE__{
          name: String.t(),
          chapters: [Datumo.Model.Chapter.t()],
          produced_elsewhere: [String.t()],
          replaced: [Datumo.Model.Replacement.t()]
        }

  defmodule Replacement do
    @moduledoc """
    A deployed event that a new one replaced (`replaced/2`): its type, the
    types that took its place (`by`), and why (`because`: `:fields`, `:tags`
    or `:meaning`). A record of the change, read by `mix datumo.freeze
    --report`; no query reads both types because of it.
    """
    defstruct type: nil, by: [], because: nil

    @type t :: %__MODULE__{type: String.t(), by: [String.t()], because: atom()}
  end

  defmodule Chapter do
    @moduledoc "A chapter of the model: a name and its slices, in order."
    defstruct name: nil, slices: []
    @type t :: %__MODULE__{name: String.t(), slices: [Datumo.Model.Slice.t()]}
  end

  defmodule Element do
    @moduledoc """
    A model element bound to code: its name in the model and its module (`nil`
    in a reference model). An event also carries its `tags` (as
    `Datumo.Event` names them: `plot_id` → `"plot"`), unique and sorted; `nil` when not
    known.
    """
    defstruct name: nil, module: nil, tags: nil

    @type t :: %__MODULE__{
            name: String.t(),
            module: module() | nil,
            tags: [String.t()] | nil
          }
  end

  defmodule Slice do
    @moduledoc """
    One slice. `type` is `:state_change`, `:state_view` or `:automation`; the
    other fields are filled as the kind needs (`nil` / `[]` otherwise).
    """
    defstruct name: nil,
              type: nil,
              command: nil,
              decider: nil,
              produces: [],
              read_model: nil,
              reads: [],
              processor: nil,
              todo: nil,
              scenarios: nil,
              scenarios_module: nil,
              access: nil

    @type t :: %__MODULE__{}
  end

  defmodule Scenario do
    @moduledoc """
    A slice's scenario, as the model knows it: its name, the events it's
    `given` (their names; `nil` when not known), the command it decides
    (`when`, `nil` for a view), the events it expects (`then`, `nil` when it
    expects no `{:ok, events}`) and the error it expects (`error`, the reason
    of `{:error, reason}`). See `Datumo.Model.Scenarios`.
    """
    defstruct name: nil, given: nil, when: nil, then: nil, error: nil

    @type t :: %__MODULE__{
            name: String.t(),
            given: [String.t()] | nil,
            when: String.t() | nil,
            then: [String.t()] | nil,
            error: String.t() | nil
          }
  end

  @kinds [:state_change, :state_view, :automation]

  @locals_without_parens [
    chapter: 2,
    state_change: 2,
    state_view: 2,
    automation: 2,
    command: 1,
    command: 2,
    decider: 1,
    produces: 1,
    read_model: 1,
    read_model: 2,
    reads: 1,
    processor: 2,
    todo: 1,
    scenarios: 1,
    access: 1,
    produced_elsewhere: 1,
    replaced: 2,
    # Datumo.Model.Scenarios
    scenario: 2,
    given: 1,
    decide: 1,
    read: 1,
    expect: 1
  ]

  @doc """
  The DSL's words, for the formatter. Datumo exports them, so an app whose
  `.formatter.exs` has `import_deps: [:datumo]` formats the model without
  parentheses.
  """
  def locals_without_parens, do: @locals_without_parens

  @doc "The slices of a model, flattened, each with its chapter name."
  def slices(%__MODULE__{chapters: chapters}) do
    for chapter <- chapters, slice <- chapter.slices, do: {chapter.name, slice}
  end

  ## The DSL

  defmacro __using__(opts) do
    quote do
      import Datumo.Model,
        only: [
          chapter: 2,
          state_change: 2,
          state_view: 2,
          automation: 2,
          command: 1,
          command: 2,
          decider: 1,
          produces: 1,
          read_model: 1,
          read_model: 2,
          reads: 1,
          processor: 2,
          todo: 1,
          scenarios: 1,
          access: 1,
          produced_elsewhere: 1,
          replaced: 2
        ]

      @datumo_name Keyword.fetch!(unquote(opts), :name)
      @datumo_store Keyword.get(unquote(opts), :store)
      @datumo_identity Keyword.get(unquote(opts), :identity)
      Module.register_attribute(__MODULE__, :datumo_chapters, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_slices, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_replaced, accumulate: true)
      @datumo_chapter nil
      @datumo_slice nil
      @datumo_produced_elsewhere []
      @before_compile Datumo.Model
    end
  end

  @doc "A chapter: a name and a block of slices."
  defmacro chapter(name, do: block) do
    quote do
      if @datumo_chapter,
        do: raise(ArgumentError, "chapter #{inspect(unquote(name))} inside another chapter")

      @datumo_chapter unquote(name)
      Module.delete_attribute(__MODULE__, :datumo_slices)
      Module.register_attribute(__MODULE__, :datumo_slices, accumulate: true)
      unquote(block)
      @datumo_chapters {unquote(name), Enum.reverse(@datumo_slices)}
      @datumo_chapter nil
    end
  end

  for kind <- @kinds do
    @doc "A #{kind |> to_string() |> String.replace("_", " ")} slice."
    defmacro unquote(kind)(name, do: block) do
      kind = unquote(kind)

      quote do
        unless @datumo_chapter,
          do: raise(ArgumentError, "slice #{inspect(unquote(name))} outside a chapter")

        @datumo_slice %Datumo.Model.Slice{name: unquote(name), type: unquote(kind)}
        unquote(block)
        @datumo_slices @datumo_slice
        @datumo_slice nil
      end
    end
  end

  @doc "The slice's command struct. `name:` is its board title (default: the module's last segment)."
  defmacro command(module, opts \\ []), do: put(:command, element(module, opts))

  @doc "The slice's decider (`use Datumo.StateChange`)."
  defmacro decider(module), do: put(:decider, module)

  @doc "The event(s) the slice's command produces: a module or a list."
  defmacro produces(modules), do: put(:produces, modules)

  @doc "The slice's read model (`Datumo.StateView`). `name:` is its board title (default: the slice's)."
  defmacro read_model(module, opts \\ []), do: put(:read_model, element(module, opts))

  @doc "The events the read model reads: a module or a list."
  defmacro reads(modules), do: put(:reads, modules)

  @doc "The automation's processor. `name:` is its board title."
  defmacro processor(module, opts), do: put(:processor, element(module, opts))

  @doc """
  The read model whose to-do list the automation works, by name; `:none` when
  the system starts it with no to-do list (it runs when the app boots).
  """
  defmacro todo(name), do: put(:todo, name)

  @doc """
  The slice's scenarios: a module that `use`s `Datumo.Model.Scenarios`, in
  the slice's folder.
  """
  defmacro scenarios(module), do: put(:scenarios_module, module)

  @doc """
  Who may call the slice through the model's entry point (`execute/3`,
  `read/3`): `:public`, or a name the app's identity module knows
  (`access :member`), checked with its `allowed?/2`. A slice without `access`
  can't be called that way. An automation has none: it acts as `:system`.
  See `Datumo.Identity`.
  """
  defmacro access(name), do: put(:access, name)

  @doc """
  Events views read whose producing slice isn't in the model yet. While an app
  moves into the model slice by slice, this list says what's still outside;
  it should only shrink.

  An entry can also be a type string, for an event no struct carries: a
  retired slice's events stay in the store and a view may keep folding them,
  or the producing slice isn't built yet. A view reads such a type as the
  string (`reads [Slices.LendBook.BookLent, "BookReserved"]`), and only once
  it's declared here.
  """
  defmacro produced_elsewhere(modules) do
    quote do
      @datumo_produced_elsewhere List.wrap(unquote(modules))
    end
  end

  @doc """
  A deployed event that new events replaced, kept in the model as a record:

      replaced "PlotSurveyed", by: "PlotMeasured", because: :fields
      replaced "LoanMade", by: ["BookLent", "DepositTaken"], because: :meaning

  A deployed event never changes (`Datumo.Rules.FrozenEvents`): a different
  shape, different tags or a different meaning is a new event. This says which
  one took its place and why: `:fields`, `:tags` or `:meaning`.
  `mix datumo.freeze --report` counts them.

  The type stays known to the model, like `produced_elsewhere`: views may read
  it as a string (`reads ["PlotSurveyed", …]`) and scenarios may be given it.
  It's a record, not lineage: no query reads both types because of it.
  Readers that need the old facts name both types.
  """
  defmacro replaced(type, opts) do
    quote do
      if @datumo_chapter,
        do: raise(ArgumentError, "replaced #{inspect(unquote(type))} inside a chapter")

      @datumo_replaced {unquote(type), unquote(opts)}
    end
  end

  defp element(module, opts) do
    quote do: {:element, unquote(module), unquote(opts)}
  end

  defp put(key, value) do
    quote do
      unless @datumo_slice,
        do: raise(ArgumentError, "#{unquote(key)} outside a slice")

      @datumo_slice Map.put(@datumo_slice, unquote(key), unquote(value))
    end
  end

  defmacro __before_compile__(env) do
    name = Module.get_attribute(env.module, :datumo_name)
    chapters = env.module |> Module.get_attribute(:datumo_chapters) |> Enum.reverse()
    elsewhere = Module.get_attribute(env.module, :datumo_produced_elsewhere)
    replaced = env.module |> Module.get_attribute(:datumo_replaced) |> Enum.reverse()

    {model, problems} = build(name, chapters, elsewhere, replaced)

    if problems != [] do
      raise CompileError,
        file: env.file,
        line: 0,
        description:
          "the model #{inspect(env.module)} breaks #{length(problems)} check(s):\n" <>
            Enum.map_join(problems, "\n", &("  * " <> &1))
    end

    store = Module.get_attribute(env.module, :datumo_store)
    identity = Module.get_attribute(env.module, :datumo_identity)

    quote do
      @doc "The model as data."
      def __datumo_model__, do: unquote(Macro.escape(model))

      @doc false
      def __datumo_identity__, do: unquote(identity)

      @doc false
      def __datumo_store__, do: unquote(Macro.escape(store))

      @doc """
      Decides the state change `slice` with `params`, on behalf of `actor`.
      See `Datumo.Entry.execute/6`.
      """
      def execute(slice, params, actor),
        do:
          Datumo.Entry.execute(
            __datumo_model__(),
            unquote(Macro.escape(store)),
            unquote(identity),
            slice,
            params,
            actor
          )

      @doc """
      Reads the state view `view` with `args`, on behalf of `actor`.
      See `Datumo.Entry.read/6`.
      """
      def read(view, args, actor),
        do:
          Datumo.Entry.read(
            __datumo_model__(),
            unquote(Macro.escape(store)),
            unquote(identity),
            view,
            args,
            actor
          )
    end
  end

  ## Building and checking

  @doc false
  def build(name, declared, elsewhere, replaced \\ []) do
    {replaced, replaced_problems} = Enum.map_reduce(replaced, [], &replacement/2)

    undeclared =
      undeclared_types(declared, elsewhere ++ Enum.map(replaced, & &1.type))

    {chapters, problems} =
      Enum.map_reduce(declared, [], fn {chapter_name, slices}, problems ->
        {slices, more} =
          Enum.map_reduce(slices, [], fn slice, acc ->
            {slice, found} = resolve(slice)
            {slice, acc ++ Enum.map(found, &"#{chapter_name} / #{slice.name}: #{&1}")}
          end)

        {%Chapter{name: chapter_name, slices: slices}, problems ++ more}
      end)

    {elsewhere, elsewhere_problems} = Enum.map_reduce(elsewhere, [], &event_name/2)

    model = %__MODULE__{
      name: name,
      chapters: chapters,
      produced_elsewhere: elsewhere,
      replaced: replaced
    }

    {model,
     problems ++
       elsewhere_problems ++
       replaced_problems ++ undeclared ++ model_problems(model) ++ replacement_problems(model)}
  end

  @becauses [:fields, :tags, :meaning]

  defp replacement({type, opts}, problems) do
    {type, problems} = event_name(type, problems)
    say = &"replaced #{inspect(type)}: #{&1}"

    {by, problems} =
      opts |> Keyword.get(:by, []) |> List.wrap() |> Enum.map_reduce(problems, &event_name/2)

    because = Keyword.get(opts, :because)
    unknown = Keyword.keys(opts) -- [:by, :because]

    problems =
      problems ++
        if(unknown != [], do: [say.("unknown option(s) #{inspect(unknown)}")], else: []) ++
        if(by == [], do: [say.("needs `by:`, the event(s) that took its place")], else: []) ++
        if(type in by, do: [say.("it can't replace itself")], else: []) ++
        if(because in @becauses,
          do: [],
          else: [say.("`because:` is one of #{inspect(@becauses)}, not #{inspect(because)}")]
        )

    {%Replacement{type: type, by: by, because: because}, problems}
  end

  # Runs on the built model: the types are names by now.
  defp replacement_problems(%__MODULE__{replaced: replaced} = model) do
    producers =
      Enum.group_by(
        for({_, s} <- slices(model), e <- s.produces, do: {e.name, s.name}),
        &elem(&1, 0),
        &elem(&1, 1)
      )

    known =
      MapSet.new(Map.keys(producers) ++ model.produced_elsewhere ++ Enum.map(replaced, & &1.type))

    types = Enum.map(replaced, & &1.type)

    Enum.map(Enum.uniq(types -- Enum.uniq(types)), &"replaced #{inspect(&1)} is declared twice") ++
      for(
        %Replacement{type: type} <- replaced,
        slice <- Map.get(producers, type, []),
        do:
          "replaced #{inspect(type)}: the slice #{inspect(slice)} still produces it; " <>
            "a replaced event is one no slice produces any more"
      ) ++
      for(
        %Replacement{type: type, by: by} <- replaced,
        new <- by,
        not MapSet.member?(known, new),
        do:
          "replaced #{inspect(type)}: #{inspect(new)} isn't an event of the model " <>
            "(produced by a slice, in `produced_elsewhere`, or itself replaced)"
      )
  end

  # A view may read a type string only when the model declares it in
  # `produced_elsewhere`: an event with no struct is said once, on purpose.
  # Runs on the slices as declared, before modules become names.
  defp undeclared_types(chapters, elsewhere) do
    declared = for type <- elsewhere, is_binary(type), into: MapSet.new(), do: type

    for {chapter, slices} <- chapters,
        slice <- slices,
        type <- List.wrap(slice.reads),
        is_binary(type),
        not MapSet.member?(declared, type),
        do:
          "#{chapter} / #{slice.name}: reads the type #{inspect(type)}, which has no struct; " <>
            "declare it in `produced_elsewhere`"
  end

  defp resolve(%Slice{} = slice) do
    {command, p1} = resolve_element(slice.command, :struct, nil)
    {decider, p2} = resolve_module(slice.decider, Datumo.StateChange)
    {produces, p3} = slice.produces |> List.wrap() |> Enum.map_reduce([], &event_element/2)
    {read_model, p4} = resolve_element(slice.read_model, Datumo.StateView, slice.name)
    {reads, p5} = slice.reads |> List.wrap() |> Enum.map_reduce([], &event_name/2)
    {processor, p6} = resolve_element(slice.processor, :module, nil)

    slice = %{
      slice
      | command: command,
        decider: decider,
        produces: produces,
        read_model: read_model,
        reads: reads,
        processor: processor
    }

    {slice, p7} = resolve_scenarios(slice)

    {slice, p1 ++ p2 ++ p3 ++ p4 ++ p5 ++ p6 ++ shape_problems(slice) ++ p7}
  end

  defp resolve_scenarios(%Slice{scenarios_module: nil} = slice), do: {slice, []}

  defp resolve_scenarios(%Slice{scenarios_module: module} = slice) do
    with {:module, _} <- Code.ensure_compiled(module),
         true <- Datumo.Exported.exported?(module, :__datumo_scenarios__, 0) do
      %{slice: owner, scenarios: metas} = module.__datumo_scenarios__()
      {scenarios, problems} = Enum.map_reduce(metas, [], &scenario(&1, &2, slice))
      names = Enum.map(scenarios, & &1.name)

      problems =
        if(owner != slice.name,
          do: ["#{inspect(module)} has the scenarios of #{inspect(owner)}"],
          else: []
        ) ++
          if(scenarios == [], do: ["#{inspect(module)} has no scenarios"], else: []) ++
          for(
            name <- Enum.uniq(names -- Enum.uniq(names)),
            do: "scenario #{inspect(name)} is declared twice"
          ) ++ problems

      {%{slice | scenarios: scenarios}, problems}
    else
      {:error, _} ->
        {slice, ["#{inspect(module)} doesn't exist"]}

      false ->
        {slice, ["#{inspect(module)} isn't a scenarios module (use Datumo.Model.Scenarios)"]}
    end
  end

  defp scenario(meta, problems, %Slice{} = slice) do
    say = fn message -> "scenario #{inspect(meta.name)}: #{message}" end
    expected = if slice.type == :state_view, do: :read, else: :decide

    action =
      if meta.action == expected,
        do: [],
        else: [say.("#{article(slice.type)} #{kind(slice)}'s scenario says `#{expected}`")]

    {command, command_problems} = scenario_command(meta, slice, say)
    {given, given_problems} = scenario_events(meta.given, say, "given")

    produced = Map.new(slice.produces, &{&1.module, &1.name})

    {then, then_problems} =
      case meta.then do
        nil ->
          {nil, []}

        modules ->
          {names, found} = scenario_events(modules, say, "expect")

          not_produced =
            for module <- modules,
                is_atom(module),
                not Map.has_key?(produced, module),
                do: say.("expects #{inspect(module)}, which the slice doesn't produce")

          {names, found ++ not_produced}
      end

    scenario = %Scenario{
      name: meta.name,
      given: given,
      when: command,
      then: then,
      error: meta.error
    }

    {scenario, problems ++ action ++ command_problems ++ given_problems ++ then_problems}
  end

  defp scenario_command(%{action: :decide, input: nil}, _slice, say),
    do: {nil, [say.("decides something that isn't a struct literal")]}

  defp scenario_command(%{action: :decide, input: input}, %Slice{command: %Element{} = c}, say) do
    if input == c.module,
      do: {c.name, []},
      else:
        {nil,
         [say.("decides %#{inspect(input)}{}, not the slice's command #{inspect(c.module)}")]}
  end

  defp scenario_command(_meta, _slice, _say), do: {nil, []}

  defp scenario_events(nil, _say, _what), do: {nil, []}

  defp scenario_events(events, say, what) do
    Enum.map_reduce(events, [], fn
      {:unknown, expr}, acc ->
        {expr, acc ++ [say.("#{what} #{expr}: not an event struct or a %{type: …} map")]}

      type, acc when is_binary(type) ->
        {type, acc}

      module, acc ->
        {name, found} = event_name(module, [])
        {name, acc ++ Enum.map(found, &say.(&1))}
    end)
  end

  defp resolve_element(nil, _kind, _default), do: {nil, []}

  defp resolve_element({:element, module, opts}, kind, default) do
    {module, problems} = resolve_module(module, kind)
    default = default || module |> Module.split() |> List.last()
    {%Element{name: Keyword.get(opts, :name, default), module: module}, problems}
  end

  defp resolve_module(nil, _kind), do: {nil, []}

  defp resolve_module(module, kind) do
    case Code.ensure_compiled(module) do
      {:module, _} -> {module, kind_problems(module, kind)}
      {:error, _} -> {module, ["#{inspect(module)} doesn't exist"]}
    end
  end

  defp kind_problems(_module, :module), do: []

  defp kind_problems(module, :struct) do
    if Datumo.Exported.exported?(module, :__struct__, 0),
      do: [],
      else: ["#{inspect(module)} isn't a struct"]
  end

  defp kind_problems(module, behaviour) do
    behaviours =
      module.module_info(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()

    if behaviour in behaviours,
      do: [],
      else: ["#{inspect(module)} doesn't implement #{inspect(behaviour)}"]
  end

  defp event_element(module, problems) do
    {name, problems} = event_name(module, problems)
    {%Element{name: name, module: module, tags: event_tags(module)}, problems}
  end

  defp event_tags(module) when is_atom(module) do
    impl = Module.concat(Datumo.Event, module)

    if Code.ensure_loaded?(impl) and Datumo.Exported.exported?(impl, :spec, 0),
      do: impl.spec().tags |> Enum.map(&to_string/1) |> Enum.uniq() |> Enum.sort()
  end

  defp event_tags(_type), do: nil

  # A type string: an event no struct carries. `build/3` checks it's declared.
  defp event_name(type, problems) when is_binary(type), do: {type, problems}

  defp event_name(module, problems) do
    impl = Module.concat(Datumo.Event, module)

    with {:module, _} <- Code.ensure_compiled(module),
         {:module, _} <- Code.ensure_compiled(impl),
         true <- Datumo.Exported.exported?(impl, :spec, 0) do
      {impl.spec().type, problems}
    else
      _ ->
        {inspect(module), problems ++ ["#{inspect(module)} isn't an event (derive Datumo.Event)"]}
    end
  end

  defp shape_problems(%Slice{type: :state_change} = s) do
    missing(s, [:command, :decider, :produces]) ++
      extra(s, [:read_model, :reads, :processor, :todo]) ++ access_problems(s)
  end

  defp shape_problems(%Slice{type: :state_view} = s) do
    missing(s, [:read_model, :reads]) ++
      extra(s, [:command, :decider, :produces, :processor, :todo]) ++ access_problems(s)
  end

  defp shape_problems(%Slice{type: :automation} = s) do
    missing(s, [:processor, :todo, :command, :decider, :produces]) ++
      extra(s, [:read_model, :reads, :access])
  end

  defp access_problems(%Slice{access: access}) when is_nil(access) or is_atom(access), do: []

  defp access_problems(%Slice{access: access}),
    do: ["`access` is a name (an atom), not #{inspect(access)}"]

  defp missing(slice, keys) do
    for key <- keys,
        Map.get(slice, key) in [nil, []],
        do: "#{article(slice.type)} #{kind(slice)} needs `#{key}`"
  end

  defp extra(slice, keys) do
    for key <- keys,
        Map.get(slice, key) not in [nil, []],
        do: "#{article(slice.type)} #{kind(slice)} has no `#{key}`"
  end

  defp kind(%Slice{type: type}), do: type |> to_string() |> String.replace("_", " ")

  defp model_problems(model) do
    slices = slices(model)
    names = Enum.map(slices, fn {_, s} -> s.name end)
    duplicated = Enum.uniq(names -- Enum.uniq(names))

    produced =
      MapSet.new(
        for({_, s} <- slices, e <- s.produces, do: e.name) ++
          model.produced_elsewhere ++ Enum.map(model.replaced, & &1.type)
      )

    views = for {_, %Slice{type: :state_view} = s} <- slices, s.read_model, do: s.read_model.name

    unproduced_given =
      for {chapter, s} <- slices,
          scenario <- s.scenarios || [],
          type <- Enum.uniq(scenario.given || []),
          not MapSet.member?(produced, type),
          do:
            "#{chapter} / #{s.name}: scenario #{inspect(scenario.name)} is given #{type}, " <>
              "which no slice of the model produces (if a slice outside the model does, list it in `produced_elsewhere`)"

    shared_processors =
      for {_, %Slice{type: :automation, processor: %Element{module: m}} = s} <- slices,
          m != nil do
        {m, s.name}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.filter(fn {_, names} -> length(names) > 1 end)
      |> Enum.sort()
      |> Enum.map(fn {m, names} ->
        "processor #{inspect(m)} runs #{length(names)} automations " <>
          "(#{Enum.map_join(names, ", ", &inspect/1)}): a processor runs one automation; " <>
          "make it one command whose decider chooses between the outcomes"
      end)

    Enum.map(duplicated, &"slice #{inspect(&1)} is declared twice") ++
      shared_processors ++
      unproduced_given ++
      for {chapter, s} <- slices,
          problem <-
            Enum.map(Enum.reject(s.reads, &MapSet.member?(produced, &1)), fn type ->
              "reads #{type}, which no slice of the model produces (if a slice outside the model does, list it in `produced_elsewhere`)"
            end) ++
              if(s.type == :automation and s.todo not in views and s.todo not in [nil, :none],
                do: ["its todo #{inspect(s.todo)} isn't a state view of the model"],
                else: []
              ),
          do: "#{chapter} / #{s.name}: #{problem}"
  end

  ## Comparing two models

  @doc """
  The differences between a model in code and a reference model, as
  `{slice_name, message}`: slices on one side only, a different kind, any part
  whose names differ (command, produced events, read model, events read,
  processor, to-do list), and an event's tags when the reference knows them.
  Chapters don't count: a slice can move between chapters without changing
  what it does. Every slice of the reference is expected in the code: the
  reference holds only what should be built.
  """
  def diff(%__MODULE__{} = code, %__MODULE__{} = reference) do
    code_slices = Map.new(slices(code), fn {_, s} -> {s.name, s} end)
    ref_slices = Map.new(slices(reference), fn {_, s} -> {s.name, s} end)

    missing =
      for name <- Map.keys(ref_slices) -- Map.keys(code_slices),
          do: {name, "#{name}: in the reference, not in the model"}

    invented =
      for name <- Map.keys(code_slices) -- Map.keys(ref_slices),
          do: {name, "#{name}: in the model, not in the reference"}

    differing =
      for {name, c} <- code_slices,
          r = ref_slices[name],
          r != nil,
          message <- compare(c, r),
          do: {name, "#{name}: #{message}"}

    Enum.sort(missing ++ invented ++ differing)
  end

  defp compare(%Slice{type: t1}, %Slice{type: t2}) when t1 != t2,
    do: [
      "#{article(t1)} #{kind_name(t1)} in the model, #{article(t2)} #{kind_name(t2)} in the reference"
    ]

  defp compare(c, r) do
    [
      same("command", name(c.command), name(r.command)),
      same("produces", names(c.produces), names(r.produces)),
      same("read model", name(c.read_model), name(r.read_model)),
      same("reads", Enum.sort(c.reads), Enum.sort(r.reads)),
      same("processor", name(c.processor), name(r.processor)),
      same("todo", c.todo, r.todo),
      if(r.access, do: same("access", c.access, r.access))
    ]
    |> Enum.reject(&is_nil/1)
    |> Kernel.++(tag_differences(c.produces, r.produces))
    |> Kernel.++(scenario_differences(c.scenarios, r.scenarios))
  end

  # Compared only when both sides have scenarios: a slice whose scenarios
  # aren't in the model yet keeps them as plain tests.
  defp scenario_differences(nil, _reference), do: []
  defp scenario_differences(_code, nil), do: []

  defp scenario_differences(code, reference) do
    code = Map.new(code, &{&1.name, &1})
    reference = Map.new(reference, &{&1.name, &1})

    missing =
      for name <- Map.keys(reference) -- Map.keys(code),
          do: "scenario #{inspect(name)}: in the reference, not in the model"

    invented =
      for name <- Map.keys(code) -- Map.keys(reference),
          do: "scenario #{inspect(name)}: in the model, not in the reference"

    differing =
      for {name, c} <- Enum.sort(code),
          r = reference[name],
          r != nil,
          key <- [:given, :when, :then, :error],
          Map.get(c, key) != nil and Map.get(r, key) != nil,
          Map.get(c, key) != Map.get(r, key),
          do:
            "scenario #{inspect(name)}: #{key} is #{inspect(Map.get(c, key))} in the model, " <>
              "#{inspect(Map.get(r, key))} in the reference"

    Enum.sort(missing ++ invented) ++ differing
  end

  defp tag_differences(code_events, ref_events) do
    code_tags = Map.new(code_events, &{&1.name, &1.tags})

    for %Element{name: event, tags: tags} <- ref_events,
        tags != nil,
        Map.has_key?(code_tags, event),
        tags |> Enum.uniq() |> Enum.sort() != code_tags[event],
        do:
          "#{event}: tags #{inspect(code_tags[event])} in the model, " <>
            "#{inspect(tags |> Enum.uniq() |> Enum.sort())} in the reference"
  end

  defp same(_what, value, value), do: nil

  defp same(what, code, reference),
    do: "#{what} is #{inspect(code)} in the model, #{inspect(reference)} in the reference"

  defp name(nil), do: nil
  defp name(%Element{name: name}), do: name

  defp names(elements), do: elements |> Enum.map(& &1.name) |> Enum.sort()

  defp article(:automation), do: "an"
  defp article(_type), do: "a"

  defp kind_name(type), do: type |> to_string() |> String.replace("_", " ")

  ## JSON's shape

  @doc """
  The model as plain maps with string keys, ready for `Jason.encode!/1`.
  Modules are written as their names (`"Library.Slices.LendBook.Decider"`).
  """
  def to_map(%__MODULE__{} = model) do
    %{
      "datumo_model" => 1,
      "name" => model.name,
      "produced_elsewhere" => model.produced_elsewhere,
      "chapters" =>
        for chapter <- model.chapters do
          %{"name" => chapter.name, "slices" => Enum.map(chapter.slices, &slice_to_map/1)}
        end
    }
    |> put_some(
      "replaced",
      for r <- model.replaced do
        %{"type" => r.type, "by" => r.by, "because" => to_string(r.because)}
      end
    )
  end

  defp slice_to_map(%Slice{} = s) do
    %{"name" => s.name, "type" => to_string(s.type)}
    |> put_some("command", element_to_map(s.command))
    |> put_some("decider", module_name(s.decider))
    |> put_some("produces", Enum.map(s.produces, &element_to_map/1))
    |> put_some("read_model", element_to_map(s.read_model))
    |> put_some("reads", s.reads)
    |> put_some("processor", element_to_map(s.processor))
    |> put_some("todo", if(s.todo == :none, do: false, else: s.todo))
    |> put_some("scenarios_module", module_name(s.scenarios_module))
    |> put_some("access", s.access && to_string(s.access))
    |> put_known("scenarios", s.scenarios && Enum.map(s.scenarios, &scenario_to_map/1))
  end

  defp scenario_to_map(%Scenario{} = s) do
    %{"name" => s.name}
    |> put_known("given", s.given)
    |> put_some("when", s.when)
    |> put_known("then", s.then)
    |> put_some("error", s.error)
  end

  defp put_known(map, _key, nil), do: map
  defp put_known(map, key, value), do: Map.put(map, key, value)

  defp put_tags(map, nil), do: map
  defp put_tags(map, tags), do: Map.put(map, "tags", tags)

  defp put_some(map, _key, value) when value in [nil, []], do: map
  defp put_some(map, key, value), do: Map.put(map, key, value)

  defp element_to_map(nil), do: nil

  defp element_to_map(%Element{name: name, module: module, tags: tags}),
    do: %{"name" => name} |> put_some("module", module_name(module)) |> put_tags(tags)

  defp module_name(nil), do: nil
  defp module_name(module), do: inspect(module)

  @doc """
  The inverse of `to_map/1`. Raises `ArgumentError` on an unknown key, an
  unknown slice type or a version other than 1, so a hand-edited file can't
  drift silently. Modules come back as atoms; they aren't checked to exist.
  """
  def from_map(%{"datumo_model" => 1} = map) do
    known!(map, ~w(datumo_model name produced_elsewhere replaced chapters), "the model")

    %__MODULE__{
      name: map["name"],
      produced_elsewhere: map["produced_elsewhere"] || [],
      replaced:
        for r <- map["replaced"] || [] do
          known!(r, ~w(type by because), "a replacement")
          because = r["because"]

          unless because in Enum.map(@becauses, &to_string/1),
            do: raise(ArgumentError, "unknown replacement reason #{inspect(because)}")

          %Replacement{
            type: r["type"],
            by: r["by"] || [],
            because: String.to_existing_atom(because)
          }
        end,
      chapters:
        for chapter <- map["chapters"] || [] do
          known!(chapter, ~w(name slices), "a chapter")

          %Chapter{
            name: chapter["name"],
            slices: Enum.map(chapter["slices"] || [], &slice_from_map/1)
          }
        end
    }
  end

  def from_map(map),
    do:
      raise(
        ArgumentError,
        "not a Datumo model (version 1): #{inspect(Map.take(map, ["datumo_model"]))}"
      )

  defp slice_from_map(map) do
    known!(
      map,
      ~w(name type command decider produces read_model reads processor todo scenarios_module scenarios access),
      "a slice"
    )

    type =
      case map["type"] do
        t when t in ~w(state_change state_view automation) -> String.to_existing_atom(t)
        other -> raise ArgumentError, "unknown slice type #{inspect(other)}"
      end

    %Slice{
      name: map["name"],
      type: type,
      command: element_from_map(map["command"]),
      decider: module_from_name(map["decider"]),
      produces: Enum.map(map["produces"] || [], &element_from_map/1),
      read_model: element_from_map(map["read_model"]),
      reads: map["reads"] || [],
      processor: element_from_map(map["processor"]),
      todo: if(map["todo"] == false, do: :none, else: map["todo"]),
      scenarios_module: module_from_name(map["scenarios_module"]),
      scenarios: map["scenarios"] && Enum.map(map["scenarios"], &scenario_from_map/1),
      access: map["access"] && String.to_atom(map["access"])
    }
  end

  defp scenario_from_map(map) do
    known!(map, ~w(name given when then error), "a scenario")

    %Scenario{
      name: map["name"],
      given: map["given"],
      when: map["when"],
      then: map["then"],
      error: map["error"]
    }
  end

  defp element_from_map(nil), do: nil

  defp element_from_map(map) do
    known!(map, ~w(name module tags), "an element")
    %Element{name: map["name"], module: module_from_name(map["module"]), tags: map["tags"]}
  end

  defp module_from_name(nil), do: nil
  defp module_from_name(name), do: Module.concat([name])

  defp known!(map, keys, what) do
    case Map.keys(map) -- keys do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown key(s) in #{what}: #{inspect(unknown)}"
    end
  end
end
