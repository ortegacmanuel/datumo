defmodule Mix.Tasks.Datumo.Gen.Actor do
  @shortdoc "Declares who uses the system: an actor, its lanes, its home"
  @moduledoc """
  Writes an actor in the model's `actors` block (see «Actors» in
  `Datumo.Model`):

      mix datumo.gen.actor student "Student" --lane "Student"
      mix datumo.gen.actor admin "Administrator" --lane "Admin" \\
        --home-action "Open course" --home-view "Course catalogue"
      mix datumo.gen.actor public "Visitor"

  The name is the `access` its slices name. `--lane` (repeatable) records
  the board's lanes it stands for. `--home-view` and `--home-action`
  (repeatable, slice titles) say what its home shows, in order; without
  them its home is the default (`Datumo.Menu`). The block goes before the
  first chapter when the model has none; the order actors are declared in
  is the order a person is matched in. An actor already declared is
  replaced, keeping its home when the call says none (so a build kit can
  re-declare actors from the board without undoing the app's homes).
  """
  use Mix.Task

  @usage ~s(mix datumo.gen.actor NAME "Words" [--lane "Lane" ...] [--home-view "View" ...] [--home-action "Change" ...])

  @impl true
  def run(args) do
    {opts, argv} =
      OptionParser.parse!(args, strict: [lane: :keep, home_view: :keep, home_action: :keep])

    {name, label} =
      case argv do
        [name, label] -> {atom(name), label}
        _ -> Mix.raise(@usage)
      end

    if name == :system, do: Mix.raise(":system is the app's own code, not someone")

    views = Keyword.get_values(opts, :home_view)
    actions = Keyword.get_values(opts, :home_action)
    home = if views == [] and actions == [], do: nil, else: %{views: views, actions: actions}

    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.put_actor(ctx, {name, label, Keyword.get_values(opts, :lane), home}),
      "The model declares #{inspect(name)}."
    )
  end

  defp atom(name) do
    if name =~ ~r/^[a-z_][a-zA-Z0-9_]*$/,
      do: String.to_atom(name),
      else: Mix.raise("#{inspect(name)} isn't an access name (snake_case)")
  end
end
