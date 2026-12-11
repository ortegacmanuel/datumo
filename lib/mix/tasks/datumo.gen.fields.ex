defmodule Mix.Tasks.Datumo.Gen.Fields do
  @shortdoc "Adds fields to a command or an event, in the model and its module"
  @moduledoc """
  Adds fields to a command or an event whose fields the model declares: in
  the model, and in its module (the command's `embedded_schema`, the event's
  `defstruct` and, for `:tag` fields, its `@derive`).

      mix datumo.gen.fields LendBook due_on:date
      mix datumo.gen.fields BookLent due_on:date branch_id:string:tag

  The first argument is the command's module name or the event's type.

  A frozen event refuses: a deployed event never changes. Record the new
  fact as a new event (`mix datumo.gen.event`), and retire the old one once
  nothing produces it.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {_opts, argv} = OptionParser.parse!(args, strict: [])

    {name, tokens} =
      case argv do
        [name | [_ | _] = tokens] -> {name, tokens}
        _ -> Mix.raise("mix datumo.gen.fields LendBook due_on:date")
      end

    %{fields: fields, tags: tags} =
      Mix.DatumoGen.element!(Enum.join(["X" | tokens], " "), "fields")

    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.add_fields(ctx, name, fields, tags),
      "#{name}: #{Enum.map_join(fields, ", ", &elem(&1, 0))} added. Scenarios that build it may need them."
    )
  end
end
