defmodule Mix.Tasks.Datumo.Eject do
  @shortdoc "Writes a derived command or event to a file, and marks its line own(…)"
  @moduledoc """
  Takes a module the model derives from its line (since 0.7.95,
  `Datumo.Model.Derive`) into the app: writes it to the slice's folder, as
  the model derives it now, and makes its line say `own(Name)`. From then
  on the file is the code, and the model checks it against the line.

      mix datumo.eject "Open course" OpenCourse
      mix datumo.eject "Open course" CourseOpened

  For what a line can't say. A command that ejects keeps its slice's input
  check in its own `changeset/2` (`input:` on its `use`): the slice's
  `validates_input` line goes.
  """
  use Mix.Task

  alias Datumo.Model
  alias Datumo.Model.{Derive, Element}

  @impl true
  def run(args) do
    {_opts, argv} = OptionParser.parse!(args, strict: [])

    {title, name} =
      case argv do
        [title, name] -> {title, name}
        _ -> Mix.raise(~s|mix datumo.eject "Open course" OpenCourse|)
      end

    ctx = Mix.DatumoGen.setup()

    slice =
      case Enum.find(Model.slices(ctx.model), fn {_, s} -> s.name == title end) do
        {_, s} -> s
        nil -> Mix.raise("no slice #{inspect(title)} in the model")
      end

    {kind, element} =
      Enum.find(
        [{:command, slice.command} | Enum.map(List.wrap(slice.produces), &{:event, &1})],
        fn
          {_, %Element{module: m}} when is_atom(m) and m != nil ->
            m |> Module.split() |> List.last() == name

          _ ->
            false
        end
      ) || Mix.raise("#{title} has no command or event #{name}")

    unless element.origin == :derived,
      do: Mix.raise("#{inspect(element.module)} is the app's already: its file is the code")

    folder =
      Path.join([
        Path.dirname(ctx.model_file),
        "slices",
        Macro.underscore(Datumo.Gen.module_name(title))
      ])

    path = Path.join(folder, Macro.underscore(name) <> ".ex")
    if File.exists?(path), do: Mix.raise("#{path} exists")

    source = Derive.element_source(slice, element, kind)

    model =
      case Datumo.Gen.Edit.own_line(File.read!(ctx.model_file), title, kind, name, ctx.lwp) do
        {:ok, model} -> model
        {:error, message} -> Mix.raise("nothing changed: " <> message)
      end

    Mix.DatumoGen.apply_change(
      {:ok, [{:write, path, source}, {:write, ctx.model_file, model}]},
      "#{inspect(element.module)} is the app's now (#{path}); its line says own(#{name})."
    )
  end
end
