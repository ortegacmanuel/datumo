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

    %{config: config, model: model, model_file: model_file, app: to_string(config.app)}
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

  def element!(string, _flag) do
    case Gen.parse_element(string) do
      {:ok, element} -> element
      {:error, message} -> Mix.raise(message)
    end
  end

  def title!([title]), do: title
  def title!(_), do: Mix.raise(~s|give the slice's title, once: "Lend book"|)

  def write(spec, ctx) do
    case Gen.problems(spec, ctx.model) do
      [] -> :ok
      problems -> Mix.raise("nothing written:\n" <> Enum.map_join(problems, "\n", &"  * #{&1}"))
    end

    source = File.read!(ctx.model_file)
    entry = Gen.model_entry(spec, Gen.prefix(source, spec.namespace))

    model =
      case Gen.insert(source, spec.chapter, entry) do
        {:ok, model} -> model
        {:error, message} -> Mix.raise("nothing written: " <> message)
      end

    files = Gen.files(spec)

    for {path, source} <- files do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, format(path, source))
      Mix.shell().info([:green, "* creating ", :reset, path])
    end

    File.write!(ctx.model_file, format(ctx.model_file, model))
    Mix.shell().info([:green, "* updating ", :reset, ctx.model_file])

    Mix.Task.rerun("compile")

    Mix.shell().info("""

    #{spec.title}: in the model, with its files. Next:

      1. Make the happy path in #{spec.folder}/scenarios.ex true, add the
         failure cases, take `draft: true` out (a person: it's the spec).
      2. mix datumo.leaves #{inspect(spec.title)}   what's left to write
      3. Write the leaves (by hand or by an agent: only those).
      4. mix datumo.done #{inspect(spec.title)}     done when it passes
    """)
  end

  defp format(path, source) do
    {formatter, _opts} = Mix.Tasks.Format.formatter_for_file(path)
    formatter.(source)
  end
end
