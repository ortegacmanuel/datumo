defmodule Mix.Tasks.Datumo.Gen.Actor do
  @shortdoc "Declares who uses the system: an actor and its lanes"
  @moduledoc """
  Writes an actor in the model's `actors` block (see «Actors» in
  `Datumo.Model`):

      mix datumo.gen.actor student --lane "Student"
      mix datumo.gen.actor admin "Administrator" --lane "Admin"
      mix datumo.gen.actor public "Visitor"
      mix datumo.gen.actor student "Student" --person Ana --person Bo

  The name is the `access` its slices name; the words, when given, say it
  otherwise than the name made readable. `--lane` (repeatable) records the
  board's lanes it stands for. `--person` (repeatable, since 0.7.105) names
  its people, Event Modeling's users, a lane each in the IDE (`Bo
  (Student)`); a step says who with `by`. The block goes before the first chapter
  when the model has none; the order actors are declared in is the order a
  person is matched in. An actor already declared is replaced, keeping the
  `home:` an older model gave it, and its people when no `--person` is given.

  `--home-view` and `--home-action` are retired (since 0.7.90): where an
  actor starts is derived (`Datumo.Menu`), and what a home page shows of
  it is the app's config (`config :my_app, Datumo.Live.Home, homes: [...]`
  in `datumo_live`). They still write `home:`, with a notice.
  """
  use Mix.Task

  @usage ~s(mix datumo.gen.actor NAME ["Words"] [--lane "Lane" ...] [--person "Name" ...])

  @impl true
  def run(args) do
    {opts, argv} =
      OptionParser.parse!(args,
        strict: [lane: :keep, person: :keep, home_view: :keep, home_action: :keep]
      )

    {name, label} =
      case argv do
        [name, label] -> {atom(name), label}
        [name] -> {atom(name), nil}
        _ -> Mix.raise(@usage)
      end

    if name == :system, do: Mix.raise(":system is the app's own code, not someone")

    views = Keyword.get_values(opts, :home_view)
    actions = Keyword.get_values(opts, :home_action)
    home = if views == [] and actions == [], do: nil, else: %{views: views, actions: actions}

    if home do
      Mix.shell().info([
        :yellow,
        "--home-view and --home-action are retired (0.7.90): where an actor starts is " <>
          "derived, and a home page's choice is the app's config " <>
          "(config :my_app, Datumo.Live.Home, homes: [...]). Writing `home:` anyway.",
        :reset
      ])
    end

    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.put_actor(
        ctx,
        {name, label, Keyword.get_values(opts, :lane), Keyword.get_values(opts, :person), home}
      ),
      "The model declares #{inspect(name)}."
    )
  end

  defp atom(name) do
    if Mix.DatumoGen.snake_name?(name),
      do: String.to_atom(name),
      else: Mix.raise("#{inspect(name)} isn't an access name (snake_case)")
  end
end
