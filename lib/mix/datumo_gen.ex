defmodule Mix.DatumoGen do
  @moduledoc false
  # What the three slice generators share: reading the app and its model,
  # checking the spec, writing the files and the model's entry, compiling.

  alias Datumo.Gen

  # A field's, a reason's or an access's name, as Elixir writes it unquoted
  # (`:due_on`, `:direccion_ya_añadida`): a lowercase letter or `_`, then
  # letters, digits and `_`, in any script.
  def snake_name?(name, suffix \\ false) do
    tail = if suffix, do: "[?!]?", else: ""
    name =~ Regex.compile!("^[\\p{Ll}_][\\p{L}\\p{N}_]*" <> tail <> "$", "u")
  end

  def setup do
    config = Mix.Tasks.Datumo.Validate.config()
    module = config.model
    model = Mix.Tasks.Datumo.Validate.code_model(config)

    model_file =
      case Datumo.Gen.Shape.source(module) do
        {:ok, file} -> Path.relative_to_cwd(file)
        {:error, message} -> Mix.raise(message)
      end

    lock = Datumo.Rules.path(config, config.freeze_lock)
    lock = Datumo.Freeze.read(lock) || %{}
    frozen = lock |> Map.keys() |> MapSet.new()
    {_, formatter_opts} = Mix.Tasks.Format.formatter_for_file(model_file)

    %{
      config: config,
      model: model,
      model_file: model_file,
      app: to_string(config.app),
      namespace: config.namespace,
      frozen: frozen,
      lock: lock,
      lwp: Keyword.get(formatter_opts, :locals_without_parens, [])
    }
  end

  @doc false
  # Once the model keeps personal data, the app runs the personal layer
  # (`Datumo.Store.Personal`): a vault and a secret in development (beside
  # the store, `/data/` is ignored by git) and in the tests (in memory), and
  # `personal:` on `Datumo.App`. Production's is `mix datumo.gen.deploy`'s.
  # Each file is changed only when it says nothing of `:personal` yet.
  def ensure_personal(ctx) do
    module = ctx.config.model
    # The model as just compiled, not the one loaded before the change.
    :code.purge(module)
    :code.delete(module)
    Code.ensure_loaded!(module)

    if Datumo.Model.personal(module.__datumo_model__()) != %{} do
      app = ctx.app

      secret = fn -> :crypto.strong_rand_bytes(32) |> Base.encode64() end

      append = fn path, block ->
        if File.exists?(path) and not (File.read!(path) =~ ":personal") do
          File.write!(path, String.trim_trailing(File.read!(path)) <> "\n" <> block)
          Mix.shell().info([:green, "* updating ", :reset, path, " (:personal)"])
        end
      end

      append.("config/dev.exs", """

      # Personal data (`personal:` fields: emails, names…) is kept out of the
      # events, in a vault beside the store (Datumo.Store.Personal). This secret
      # protects nothing real; production's is mix datumo.gen.deploy's.
      config :#{app}, :personal,
        vault: {Datumo.Vault.Files, path: System.get_env("VAULT_PATH", "data/vault")},
        secret: "#{secret.()}"
      """)

      append.("config/test.exs", """

      # The vault in memory: every run of the suite starts clean, as the store does.
      config :#{app}, :personal,
        vault: {Datumo.Vault.Memory, []},
        secret: "#{secret.()}"
      """)

      application = "lib/#{app}/application.ex"

      if File.exists?(application) and not (File.read!(application) =~ "personal:") do
        source = File.read!(application)

        new =
          Regex.replace(
            ~r/(\{Datumo\.App,\s*model: [A-Za-z0-9_.]+,)/,
            source,
            "\\1 personal: Application.fetch_env!(:#{app}, :personal),",
            global: false
          )

        new =
          if new != source, do: IO.iodata_to_binary([Code.format_string!(new), "\n"]), else: new

        if new != source do
          File.write!(application, new)

          Mix.shell().info([
            :green,
            "* updating ",
            :reset,
            application,
            " (personal: on Datumo.App)"
          ])
        else
          Mix.shell().info([
            :yellow,
            "  Start Datumo.App with `personal: Application.fetch_env!(:#{app}, :personal)` (#{application})"
          ])
        end
      end
    end
  end

  @doc false
  # Applies a change's ops (`Datumo.Gen.Change`), formatted, then compiles.
  def apply_change({:error, problems}, _next) do
    Mix.raise("nothing changed:\n" <> Enum.map_join(problems, "\n", &"  * #{&1}"))
  end

  def apply_change({:ok, ops}, next) do
    for op <- ops do
      case op do
        {:write, path, source} ->
          verb = if File.exists?(path), do: "* updating ", else: "* creating "
          File.mkdir_p!(Path.dirname(path))
          File.write!(path, format(path, source))
          Mix.shell().info([:green, verb, :reset, path])

        {:delete, path} ->
          File.rm!(path)
          Mix.shell().info([:red, "* deleting ", :reset, path])
      end
    end

    # `compile` runs `compile.all` and `compile.elixir` once per task: run
    # earlier (setup), they'd be skipped and the change not compiled.
    for task <- ~w(compile.all compile.elixir), do: Mix.Task.reenable(task)
    Mix.Task.rerun("compile")
    if next, do: Mix.shell().info("\n" <> next)
  end

  def date!(nil, _flag), do: nil

  def date!(string, flag) do
    case Date.from_iso8601(string) do
      {:ok, date} -> date
      _ -> Mix.raise("--#{flag} is a date: 2026-12-11")
    end
  end

  def common(ctx, opts) do
    [
      app: ctx.app,
      namespace: ctx.config.namespace,
      chapter:
        chapter!(
          ctx,
          opts[:chapter] || Mix.raise("--chapter is required: the chapter the slice goes in")
        ),
      access: opts[:access] && String.to_atom(opts[:access]),
      by: by!(opts)
    ]
  end

  @doc """
  The new step's people (since 0.7.105): `--by "Bo"`, repeatable, the
  people of the actor `--access` names (`people:`); the model's compile
  checks them.
  """
  def by!(opts) do
    people = Keyword.get_values(opts, :by)

    if Enum.any?(people, &(String.trim(&1) == "")),
      do: Mix.raise(~s|--by takes a person's name: --by "Bo"|),
      else: people
  end

  @doc """
  The chapter `--chapter` names (since 0.7.103): its exact name, or the one
  chapter whose name starts with it (`Datumo.Gen.chapter_named/2`). A name
  no chapter has is a new chapter, at the model's end: said, so a typo shows.
  """
  def chapter!(ctx, given) do
    case Gen.chapter_named(ctx.model, given) do
      {:ok, name} ->
        name

      {:error, message} ->
        Mix.raise(message)

      {:new, name} ->
        Mix.shell().info(
          "New chapter #{inspect(name)}, at the end of the model; move it with " <>
            "mix datumo.reorder --chapter #{inspect(name)} --before \"…\""
        )

        name
    end
  end

  @doc """
  The new step's screen (since 0.7.102): `--screen "…"`; none with
  `--no-screen`; else the title, for a step a person sees (`--access`) in a
  screen model (`Datumo.Gen.screen_model?/1`). In a model whose steps don't
  name screens it says so and writes none.
  """
  def screen(ctx, opts, title) do
    cond do
      opts[:screen] && opts[:no_screen] ->
        Mix.raise("give --screen or --no-screen, not both")

      opts[:screen] ->
        if String.trim(opts[:screen]) == "",
          do: Mix.raise("--screen takes the screen's name: --screen \"My courses\""),
          else: opts[:screen]

      opts[:no_screen] || is_nil(opts[:access]) ->
        nil

      Gen.screen_model?(ctx.model) ->
        title

      true ->
        Mix.shell().info(
          "No screen line: this model's steps don't name their screens. " <>
            "Pass --screen \"…\" to name one (a `screen` line switches datumo_live to screen pages)."
        )

        nil
    end
  end

  def element!(nil, flag), do: Mix.raise("--#{flag} is required")

  def element!(string, flag) do
    case Gen.parse_element(string) do
      {:ok, element} -> marks!(element, string, flag)
      {:error, message} -> Mix.raise(message)
    end
  end

  # A command has no tags; only a command's fields are generated or optional.
  defp marks!(element, string, "command") do
    if element.tags != [],
      do: Mix.raise("#{inspect(string)}: a command has no tags (`:tag` is an event's)"),
      else: element
  end

  defp marks!(element, string, "event") do
    if element.generated != [] or element.optional != [],
      do:
        Mix.raise(
          "#{inspect(string)}: only a command's fields are `:generated` or `:optional`; an event records what was"
        ),
      else: element
  end

  defp marks!(element, _string, _flag), do: element

  def title!([title]), do: title
  def title!(_), do: Mix.raise(~s|give the slice's title, once: "Lend book"|)

  @doc """
  `--show "View"` (since 0.7.97): a repeat of the view right after the step
  just written, titled "View after Step", its lines left to write.
  """
  def show(_ctx, nil, _chapter, _step), do: :ok

  def show(_ctx, view, chapter, step) do
    ctx = setup()
    as = "#{view} after #{step}"

    case Datumo.Gen.Change.add_repeat(ctx, view, as, chapter, {:after, step}) do
      {:ok, _} = change ->
        apply_change(
          change,
          "#{as}: repeats #{view}, the result frame of #{step}; its lines are left to write."
        )

      {:error, message} ->
        Mix.raise("the slice is written, its result frame isn't: " <> message)
    end
  end

  @doc "Where `--after`/`--before` place the slice (since 0.7.97): `nil` is the chapter's end."
  def placement(opts) do
    case {opts[:after], opts[:before]} do
      {nil, nil} -> nil
      {step, nil} -> {:after, step}
      {nil, step} -> {:before, step}
      _ -> Mix.raise("give --after or --before, not both")
    end
  end

  @doc """
  The event types told above where `at` places a step in `chapter`: every
  step of the chapters before, and of `chapter` up to that point (all of it
  when `at` is `nil`).
  """
  def told_above(model, chapter, at) do
    {before, rest} = Enum.split_while(model.chapters, &(&1.name != chapter))

    here =
      case {rest, at} do
        {[], _} ->
          []

        {[c | _], nil} ->
          c.slices

        {[c | _], {:before, t}} ->
          Enum.take_while(c.slices, &(&1.name != t))

        {[c | _], {:after, t}} ->
          c.slices
          |> Enum.split_while(&(&1.name != t))
          |> then(fn {a, b} -> a ++ Enum.take(b, 1) end)
      end

    for s <- Enum.flat_map(before, & &1.slices) ++ here,
        s.type in [:state_change, :automation, :repeat],
        e <- List.wrap(s.produces),
        into: MapSet.new(),
        do: e.name
  end

  def write(spec, ctx, at \\ nil) do
    case Gen.problems(spec, ctx.model) do
      [] -> :ok
      problems -> Mix.raise("nothing written:\n" <> Enum.map_join(problems, "\n", &"  * #{&1}"))
    end

    adopted = Gen.adopted(spec, ctx.model)

    source =
      Enum.reduce(adopted, File.read!(ctx.model_file), fn type, source ->
        case Datumo.Gen.Edit.replace_contract_event(source, type, nil, ctx.lwp) do
          {:ok, source} -> source
          {:error, message} -> Mix.raise("nothing written: " <> message)
        end
      end)

    spec = Map.put(spec, :derived, Gen.derived?(spec, ctx.config.model))

    spec = %{
      spec
      | events: Gen.adopt(spec, ctx.model).events
    }

    # The alias only when the entry names a slice's module: a state change's
    # lines name none (since 0.7.95), and an unused alias warns.
    aliased = slices_alias(source, ctx, spec.namespace)
    entry = Gen.model_entry(spec, Gen.prefix(aliased, spec.namespace))

    {source, entry} =
      if aliased != source and not String.contains?(entry, "Slices."),
        do: {source, Gen.model_entry(spec, Gen.prefix(source, spec.namespace))},
        else: {aliased, entry}

    model =
      case Gen.place(source, spec.chapter, entry, at) do
        {:ok, model} -> model
        {:error, message} -> Mix.raise("nothing written: " <> message)
      end

    files =
      Enum.reject(Gen.files(spec), fn {path, _} ->
        File.exists?(path) and adopted != [] and adopted_file?(spec, adopted, path)
      end)

    for {path, source} <- files do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, format(path, source))
      Mix.shell().info([:green, "* creating ", :reset, path])
    end

    File.write!(ctx.model_file, format(ctx.model_file, model))
    Mix.shell().info([:green, "* updating ", :reset, ctx.model_file])

    Mix.Task.rerun("compile")

    if adopted != [] do
      Mix.shell().info(
        "\n#{spec.title} produces #{Enum.join(adopted, ", ")}, taken over from the contract."
      )
    end

    Mix.shell().info("""

    #{spec.title}: in the model, with its files. Next:

      1. Make its lines' values in #{ctx.model_file} the story you mean (a
         person: it's the spec); the model derives the command and events
         from them. Failure cases go in scenarios (`scenarios do … end`).
      2. mix datumo.leaves #{inspect(spec.title)}   what's left to write
      3. Write the leaves (by hand or by an agent: only those).
      4. mix datumo.done #{inspect(spec.title)}     done when the story passes
    """)

    if spec.kind != :automation and is_nil(spec[:access]) do
      Mix.shell().info(
        "It has no `access`, so no transport serves it (`Datumo.Web`, `Datumo.MCP`): " <>
          "add `access :role` to its entry when callers should reach it."
      )
    end
  end

  defp adopted_file?(spec, adopted, path) do
    Enum.any?(spec.events, fn e ->
      e.type in adopted and
        path ==
          "#{spec.folder}/#{e.module |> String.split(".") |> List.last() |> Macro.underscore()}.ex"
    end)
  end

  # The first slice of a new app's model: `alias <App>.Slices`, so entries
  # read `Slices.AddBook.…` (an empty model can't have it: an unused alias).
  def slices_alias(source, ctx, namespace) do
    if Gen.prefix(source, namespace) == "Slices." do
      source
    else
      case Datumo.Gen.Edit.add_aliases(source, ctx.config.model, ["#{namespace}.Slices"], ctx.lwp) do
        {:ok, source} -> source
        {:error, message} -> Mix.raise("nothing written: #{message}")
      end
    end
  end

  def format(path, source) do
    {formatter, _opts} = Mix.Tasks.Format.formatter_for_file(path)
    formatter.(source)
  end
end
