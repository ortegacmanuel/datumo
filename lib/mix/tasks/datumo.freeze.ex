defmodule Mix.Tasks.Datumo.Freeze do
  @shortdoc "Freezes the app's deployed events in the events lock"
  @moduledoc """
  A deployed event never changes (`Datumo.Rules.FrozenEvents`). This task
  keeps the lock that says which events are deployed (`Datumo.Freeze`).

      mix datumo.freeze
      mix datumo.freeze --check
      mix datumo.freeze --check --against path/to/deployed.lock.json
      mix datumo.freeze --report

  * With no option it **adds** to the lock every event of the model that
    isn't in it yet, frozen today, and prints what it added. It never changes
    or removes an entry: if a frozen event changed, it refuses and says how.
    The one thing it adds to an entry is its field types, once, when the
    model declares them and the entry has none (since 0.7.91).
    Run it when the code is deployed (a deploy step does it); the first run
    freezes everything as it is.
  * `--check` changes nothing: it fails (exit status 1) when the model
    changed a frozen event. With `--against`, it compares with that lock
    instead of the app's: a deploy passes the lock of the commit that's
    running, so editing the lock in the same push hides nothing.
  * `--report` counts the model's retired events (`Datumo.Model.retired/2`)
    by reason: how often a deployed event had to give way to a new one, and
    why.

  The lock is `freeze_lock:` in `config :my_app, Datumo.Rules` (default
  `priv/datumo/events.lock.json`); the model is `model:` there.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, _} =
      OptionParser.parse!(args, strict: [check: :boolean, against: :string, report: :boolean])

    config = Mix.Tasks.Datumo.Validate.config()
    model = Mix.Tasks.Datumo.Validate.code_model(config)
    file = Datumo.Rules.path(config, config.freeze_lock)

    cond do
      opts[:report] -> report(model)
      opts[:check] -> check(model, opts[:against] || file)
      opts[:against] -> Mix.raise("--against goes with --check")
      true -> freeze(model, file)
    end
  end

  defp check(model, file) do
    case Datumo.Freeze.read(file) do
      nil ->
        Mix.shell().info("no events lock at #{file}: nothing is frozen yet")

      lock ->
        case model |> Datumo.Freeze.contracts() |> Datumo.Freeze.breaches(lock) do
          [] ->
            Mix.shell().info("#{map_size(lock)} frozen event(s), none changed")

          breaches ->
            fail(breaches)
        end
    end
  end

  defp freeze(model, file) do
    lock = Datumo.Freeze.read(file) || %{}
    contracts = Datumo.Freeze.contracts(model)

    case Datumo.Freeze.breaches(contracts, lock) do
      [] ->
        typed = Datumo.Freeze.untyped(lock, contracts)
        {lock, added} = Datumo.Freeze.freeze(lock, contracts, Date.utc_today())

        if added == [] and typed == [] do
          Mix.shell().info("#{map_size(lock)} frozen event(s); nothing new to freeze")
        else
          Datumo.Freeze.write(file, lock)

          if added != [],
            do:
              Mix.shell().info(
                "froze #{length(added)} event(s) in #{file} (#{map_size(lock)} in all):\n" <>
                  Enum.map_join(added, "\n", &("  " <> &1))
              )

          if typed != [],
            do:
              Mix.shell().info(
                "recorded the field types of #{length(typed)} frozen event(s):\n" <>
                  Enum.map_join(typed, "\n", &("  " <> &1))
              )
        end

      breaches ->
        fail(breaches)
    end
  end

  defp report(model) do
    {counts, retired} = Datumo.Freeze.report(model)

    for r <- retired, do: Mix.shell().info("#{r.type} (#{r.because})")

    Mix.shell().info(
      "#{length(retired)} retired event(s): #{counts.fields} for fields, " <>
        "#{counts.tags} for tags, #{counts.meaning} for meaning, #{counts.dropped} dropped"
    )
  end

  defp fail(breaches) do
    for {_type, message} <- breaches, do: Mix.shell().error(message)
    Mix.raise("#{length(breaches)} deployed event(s) changed")
  end
end
