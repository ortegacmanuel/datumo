defmodule Mix.DatumoGen do
  @moduledoc false
  # What the three slice generators share: reading the app and its model,
  # checking the spec, writing the files and the model's entry, compiling.

  alias Datumo.Gen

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
        opts[:chapter] || Mix.raise("--chapter is required: the chapter the slice goes in"),
      access: opts[:access] && String.to_atom(opts[:access])
    ]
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

  def write(spec, ctx) do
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

    source = slices_alias(source, ctx, spec.namespace)
    entry = Gen.model_entry(spec, Gen.prefix(source, spec.namespace))

    model =
      case Gen.insert(source, spec.chapter, entry) do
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

      1. Make the happy path in #{spec.folder}/scenarios.ex true, add the
         failure cases, take `draft: true` out (a person: it's the spec).
      2. mix datumo.leaves #{inspect(spec.title)}   what's left to write
      3. Write the leaves (by hand or by an agent: only those).
      4. mix datumo.done #{inspect(spec.title)}     done when it passes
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
