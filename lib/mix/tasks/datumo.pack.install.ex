defmodule Mix.Tasks.Datumo.Pack.Install do
  @shortdoc "Brings a pack into the model: its line, and the app's hooks to write"
  @moduledoc """
  Brings a pack (`Datumo.Pack`, since 0.7.41) into the app's model: one
  `pack` line in `model.ex`, and a module with the hooks the pack asks the
  app for, each an unwritten leaf. Then prints what's left to do.

      mix datumo.pack.install Datumo.Erasure --set subject=member_id
      mix datumo.pack.install Datumo.Erasure --version 1 --hooks Library.Packs.Erasure

  Options:

    * `--version N`: the pack's model version (default: its latest).
    * `--set name=value`: a setting the pack takes, as its type says
      (repeat it for more); a list's items are comma-separated atoms
      (`--set roles=admin,member`).
    * `--access "Title=role"`: serve one of the pack's slices (repeat it
      for more), as `access:` on the pack line (`--access "Register
      account=public"`).
    * `--hooks Module`: the hooks module (default `<App>.Packs.<Pack>`).

  The pack's package must be a dependency already.
  """
  use Mix.Task

  @switches [version: :integer, set: :keep, access: :keep, hooks: :string]

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: @switches)

    pack =
      case argv do
        [name] ->
          Module.concat([name])

        _ ->
          Mix.raise("usage: mix datumo.pack.install Pack.Module [--version N] [--set name=value]")
      end

    Mix.Task.run("compile")
    ctx = Mix.DatumoGen.setup()

    spec =
      if Code.ensure_loaded?(pack) and function_exported?(pack, :__datumo_pack__, 0),
        do: pack.__datumo_pack__(),
        else:
          Mix.raise(
            "#{inspect(pack)} isn't a pack (use Datumo.Pack); is its package a dependency?"
          )

    settings =
      for set <- Keyword.get_values(opts, :set) do
        case String.split(set, "=", parts: 2) do
          [name, value] -> setting(spec, String.to_atom(name), value)
          _ -> Mix.raise("--set is name=value, not #{inspect(set)}")
        end
      end

    access =
      for a <- Keyword.get_values(opts, :access) do
        case String.split(a, "=", parts: 2) do
          [title, role] when title != "" and role != "" -> {title, String.to_atom(role)}
          _ -> Mix.raise(~s(--access is "Title=role", not #{inspect(a)}))
        end
      end

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.install_pack(ctx, pack,
        version: opts[:version],
        settings: settings,
        access: access,
        hooks: opts[:hooks]
      ),
      checklist(%{
        spec
        | hooks: Datumo.Pack.hooks(spec, opts[:version] || Enum.max(Datumo.Pack.versions(spec)))
      })
    )

    Mix.DatumoGen.ensure_personal(ctx)
  end

  defp setting(spec, name, value) do
    type =
      case List.keyfind(spec.options, name, 0) do
        {_, {type, _default}} -> type
        {_, type} -> type
        nil -> Mix.raise("#{inspect(spec.module)} has no option #{name}")
      end

    {name,
     case type do
       :atom ->
         String.to_atom(value)

       :integer ->
         String.to_integer(value)

       :boolean ->
         value == "true"

       # `roles=admin,student`: atoms, as a pack's list settings take them.
       :list ->
         value |> String.split(",", trim: true) |> Enum.map(&String.to_atom(String.trim(&1)))

       _ ->
         value
     end}
  end

  defp checklist(spec) do
    hooks =
      if spec.hooks != [],
        do:
          "  * Write the hooks (#{Enum.map_join(spec.hooks, ", ", fn {n, a} -> "#{n}/#{a}" end)}): " <>
            "`mix datumo.check` names the ones left.\n",
        else: ""

    """
    #{spec.namespace} is in the model. Still to do:
    #{hooks}  * Name it in your language: `labels:` (the chapter, slices, commands, events).
      * Serve the slices people use: `access:` (without, a pack slice isn't served).
      * Leave out what you don't use: `except:`.
      * Read its events from your slices by their type (#{spec.namespace}.…).
    """
  end
end
