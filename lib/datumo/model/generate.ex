defmodule Datumo.Model.Generate do
  @moduledoc """
  The model in code, generated from the board: what `mix datumo.gen.model`
  writes.

  For each slice the board has as built (`Datumo.Model.Board`), the slice's
  modules are found by the kit's conventions:

    * the slice's folder is its title, without accents, lowercased, with every
      run of other characters turned into `_` ("Member's loans" →
      `member_s_loans`), and its modules live under
      `<Namespace>.Slices.<Folder camelized>`;
    * a state change's command is that module plus the board's command title
      as a module segment (`LendBook`; `"Abrir Lote"` → `AbrirLote`), its
      decider `…Decider`;
    * a state view's read model is `…ReadModel`;
    * an automation's processor is `…Processor`, plus a command and decider
      as a state change;
    * an event is the module whose `Datumo.Event` type is the board's title,
      wherever it lives (preferring the producing slice's own).

  A slice goes in the model only if all of it is found and passes
  `Datumo.Model`'s checks; otherwise it's **skipped**, with the reason, and
  belongs in the `:board_model` rule's `pending` list until it's fixed.
  Events a modelled view reads whose producing slice was skipped go in
  `produced_elsewhere`.

  An element the board draws as a **copy** (the same read model on another
  screen, the same command from another page) is found in its original's
  slice. Processors with the same title are one actor, drawn in every slice
  it acts in: an automation with no `…Processor` of its own uses the one
  in another slice with a processor of that title. A view may read an event type no struct carries (a retired slice's
  events stay in the store; the producing slice isn't built yet) when its
  read model's code names the type; it's written as the type string and
  listed in `produced_elsewhere`. Otherwise the board and the code disagree,
  and the slice is skipped. An automation whose to-do view was skipped is skipped
  too.
  """

  alias Datumo.Model
  alias Datumo.Model.Slice

  @doc """
  Generate from a board model. Options: `:namespace` (required, `"Namu"`),
  `:name` (the model's name, default the namespace), `:events` (a map of event
  type → module; default every `Datumo.Event` struct under the namespace).

  Returns `%{chapters: [{chapter, [raw_slice]}], produced_elsewhere: [module],
  skipped: [{slice_name, reason}], name: name}`, which `source/2` writes.
  """
  def run(%Model{} = board, opts) do
    namespace = Keyword.fetch!(opts, :namespace)
    events = Keyword.get_lazy(opts, :events, fn -> event_modules(namespace) end)

    built =
      for(
        {chapter, slice} <- Model.slices(board),
        slice.status in [nil, "Done"],
        do: {chapter, slice}
      )
      |> Enum.uniq_by(fn {_, slice} -> slice.name end)

    actors =
      for {_, %Slice{type: :automation, processor: %{name: actor}} = s} <- built,
          reduce: %{},
          do: (acc -> Map.update(acc, actor, [s.name], &[s.name | &1]))

    {candidates, skipped} =
      Enum.reduce(built, {[], []}, fn {chapter, slice}, {ok, skipped} ->
        case candidate(slice, namespace, {events, actors}) do
          {:ok, raw} -> {[{chapter, raw} | ok], skipped}
          {:skip, reason} -> {ok, [{slice.name, reason} | skipped]}
        end
      end)

    {included, more_skipped} = settle(Enum.reverse(candidates))

    %{
      name: Keyword.get(opts, :name, namespace),
      chapters:
        included
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Enum.sort_by(&elem(&1, 0))
        |> Enum.map(fn {chapter, slices} -> {chapter, Enum.sort_by(slices, & &1.name)} end),
      produced_elsewhere: elsewhere(included),
      skipped: Enum.sort(skipped ++ more_skipped)
    }
  end

  @doc "The folder a slice title gives: \"Member's loans\" → \"member_s_loans\"."
  def folder(title) do
    title
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "_")
    |> String.trim("_")
  end

  @doc """
  The module segment a board title gives: itself when it's already one
  (`"LendBook"`), else its words joined (`"Registrar Validación del EORI"` →
  `"RegistrarValidacionDelEori"`).
  """
  def segment(title) do
    if title =~ ~r/^[A-Z][A-Za-z0-9]*$/, do: title, else: title |> folder() |> Macro.camelize()
  end

  @doc "Every `Datumo.Event` struct under `namespace`, by type."
  def event_modules(namespace) do
    structs =
      case Datumo.Event.__protocol__(:impls) do
        {:consolidated, structs} -> structs
        :not_consolidated -> Protocol.extract_impls(Datumo.Event, :code.get_path())
      end

    for struct <- structs,
        String.starts_with?(inspect(struct), namespace <> "."),
        impl = Module.concat(Datumo.Event, struct),
        Code.ensure_loaded?(impl),
        function_exported?(impl, :spec, 0),
        reduce: %{} do
      acc -> Map.update(acc, impl.spec().type, [struct], &[struct | &1])
    end
  end

  ## One slice

  defp candidate(%Slice{} = slice, namespace, {events, actors}) do
    base = base(namespace, slice.name)

    with {:ok, raw} <- raw(slice, base, events, namespace, actors),
         [] <- own_problems(raw) do
      {:ok, raw}
    else
      {:skip, reason} -> {:skip, reason}
      problems when is_list(problems) -> {:skip, Enum.join(problems, "; ")}
    end
  end

  defp base(namespace, slice_title),
    do: Module.concat([namespace, "Slices", Macro.camelize(folder(slice_title))])

  # A copied element lives in its original's slice.
  defp home(%{copy_of: original}, namespace, _base) when is_binary(original),
    do: base(namespace, original)

  defp home(_element, _namespace, base), do: base

  defp raw(%Slice{type: :state_view} = s, base, events, namespace, _actors) do
    with {:ok, read_model} <- module(home(s.read_model, namespace, base), "ReadModel"),
         {:ok, reads} <- events(s.reads, base, events, read_model) do
      {:ok,
       %Slice{
         name: s.name,
         type: :state_view,
         read_model: {:element, read_model, name_opt(name(s.read_model), s.name)},
         reads: reads
       }}
    end
  end

  defp raw(%Slice{type: type} = s, base, events, namespace, actors)
       when type in [:state_change, :automation] do
    # The decider lives with its command: in the original's slice when the
    # command is a copy.
    command_home = home(s.command, namespace, base)

    with {:ok, command_title} <- present(name(s.command), "no command on the board"),
         {:ok, command} <- module(command_home, segment(command_title)),
         {:ok, decider} <- module(command_home, "Decider"),
         {:ok, produces} <- events(Enum.map(s.produces, & &1.name), command_home, events, nil),
         {:ok, _} <- present(produces, "its command produces no event on the board"),
         {:ok, automation} <- automation(s, base, namespace, actors) do
      {:ok,
       Map.merge(
         %Slice{
           name: s.name,
           type: type,
           command: {:element, command, name_opt(command_title, last(command))},
           decider: decider,
           produces: produces
         },
         automation
       )}
    end
  end

  defp automation(%Slice{type: :state_change}, _base, _namespace, _actors), do: {:ok, %{}}

  defp automation(%Slice{type: :automation} = s, base, namespace, actors) do
    # No to-do list on the board: the system starts it (`todo :none`).
    with {:ok, processor} <- processor(s, base, namespace, actors) do
      {:ok, %{processor: {:element, processor, [name: name(s.processor)]}, todo: s.todo || :none}}
    end
  end

  # One actor, one process: a processor drawn in several slices under one
  # title has its code in one of them.
  defp processor(s, base, namespace, actors) do
    with {:skip, _} = skip <- module(home(s.processor, namespace, base), "Processor") do
      found =
        for title <- Map.get(actors, name(s.processor), []),
            title != s.name,
            {:ok, module} <- [module(base(namespace, title), "Processor")],
            uniq: true,
            do: module

      case found do
        [module] -> {:ok, module}
        _ -> skip
      end
    end
  end

  defp module(base, last) do
    module = Module.concat(base, last)

    if Code.ensure_loaded?(module),
      do: {:ok, module},
      else: {:skip, "#{inspect(module)} doesn't exist"}
  end

  # A view (`read_model` given) may read a type no struct carries (a retired
  # slice's events stay in the store; a producing slice not built yet) when its
  # code names that type: it goes in as the type string. Produced events
  # (`read_model` nil) need their struct.
  defp events(types, base, events, read_model) do
    Enum.reduce_while(types, {:ok, []}, fn type, {:ok, acc} ->
      case Map.get(events, type, []) do
        [] ->
          if read_model && names_type?(read_model, type),
            do: {:cont, {:ok, acc ++ [type]}},
            else: {:halt, {:skip, no_struct(type, read_model)}}

        modules ->
          own = Enum.find(modules, &String.starts_with?(inspect(&1), inspect(base) <> "."))
          {:cont, {:ok, acc ++ [own || modules |> Enum.sort() |> hd()]}}
      end
    end)
  end

  defp no_struct(type, nil), do: "no event module has the type #{type}"

  defp no_struct(type, read_model),
    do:
      "reads #{type} on the board: no struct has that type and #{inspect(read_model)} doesn't name it"

  defp names_type?(module, type) do
    with source when is_list(source) <- module.module_info(:compile)[:source],
         {:ok, code} <- File.read(List.to_string(source)) do
      String.contains?(code, ~s("#{type}"))
    else
      _ -> false
    end
  end

  defp present(value, _reason) when value not in [nil, []], do: {:ok, value}
  defp present(_value, reason), do: {:skip, reason}

  defp name(nil), do: nil
  defp name(%{name: name}), do: name

  defp last(module), do: module |> Module.split() |> List.last()

  # `name:` only when the board's title isn't the default.
  defp name_opt(title, default) when title in [nil, default], do: []
  defp name_opt(title, _default), do: [name: title]

  # The slice's own checks: those that don't depend on the rest of the model.
  defp own_problems(raw) do
    {_model, problems} = Model.build("check", [{"check", [raw]}], [])

    problems
    |> Enum.reject(
      &(&1 =~ "which no slice of the model produces" or &1 =~ "isn't a state view of the model" or
          &1 =~ "which has no struct; declare it")
    )
    |> Enum.map(&String.replace_prefix(&1, "check / #{raw.name}: ", ""))
  end

  ## The model as a whole

  # Automations whose to-do view isn't in the model leave it, until nothing changes.
  defp settle(included, skipped \\ []) do
    views = for {_, %Slice{type: :state_view} = s} <- included, do: view_name(s)

    {keep, drop} =
      Enum.split_with(included, fn {_, s} ->
        s.type != :automation or s.todo == :none or s.todo in views
      end)

    case drop do
      [] ->
        {keep, skipped}

      _ ->
        settle(
          keep,
          skipped ++
            for(
              {_, s} <- drop,
              do: {s.name, "its to-do list #{inspect(s.todo)} isn't in the model"}
            )
        )
    end
  end

  defp view_name(%Slice{name: name, read_model: {:element, _, opts}}),
    do: Keyword.get(opts, :name, name)

  defp elsewhere(included) do
    produced = for {_, s} <- included, e <- s.produces, into: MapSet.new(), do: e
    read = for {_, s} <- included, e <- s.reads, uniq: true, do: e
    read |> Enum.reject(&MapSet.member?(produced, &1)) |> Enum.sort()
  end

  ## Source

  @doc """
  The model module's source, formatted. Slice modules are written through
  `alias <Namespace>.Slices`.
  """
  def source(%{name: name} = generated, module, namespace) do
    slices = namespace <> ".Slices"
    mod = fn m -> m |> inspect() |> String.replace_prefix(slices <> ".", "Slices.") end
    list = fn ms -> "[" <> Enum.map_join(ms, ", ", mod) <> "]" end

    element = fn {:element, m, opts} ->
      mod.(m) <> Enum.map_join(opts, fn {:name, n} -> ", name: #{inspect(n)}" end)
    end

    slice = fn s ->
      body =
        case s.type do
          :state_change ->
            [
              "command #{element.(s.command)}",
              "decider #{mod.(s.decider)}",
              "produces #{list.(s.produces)}"
            ]

          :state_view ->
            ["read_model #{element.(s.read_model)}", "reads #{list.(s.reads)}"]

          :automation ->
            [
              "processor #{element.(s.processor)}",
              "todo #{inspect(s.todo)}",
              "command #{element.(s.command)}",
              "decider #{mod.(s.decider)}",
              "produces #{list.(s.produces)}"
            ]
        end

      "#{s.type} #{inspect(s.name)} do\n#{Enum.join(body, "\n")}\nend"
    end

    chapters =
      Enum.map_join(generated.chapters, "\n\n", fn {chapter, ss} ->
        "chapter #{inspect(chapter)} do\n#{Enum.map_join(ss, "\n\n", slice)}\nend"
      end)

    elsewhere =
      case generated.produced_elsewhere do
        [] ->
          ""

        ms ->
          "\n\n# Read by views of the model; produced by slices not in it yet.\nproduced_elsewhere #{list.(ms)}"
      end

    # No slices yet (a new app): no alias, or it'd warn as unused.
    alias_line = if generated.chapters == [], do: "", else: "\nalias #{slices}\n"

    """
    defmodule #{inspect(module)} do
      @moduledoc \"\"\"
      The event model, generated from the board by `mix datumo.gen.model`.
      Don't edit it by hand: change the board or the slice's code and
      regenerate. Checked when it compiles (`Datumo.Model`); `mix
      datumo.validate` compares it with the board.
      \"\"\"
      use Datumo.Model, name: #{inspect(name)}
      #{alias_line}
      #{chapters}#{elsewhere}
    end
    """
    |> Code.format_string!(locals_without_parens: Datumo.Model.locals_without_parens())
    |> IO.iodata_to_binary()
    |> Kernel.<>("\n")
  end
end
