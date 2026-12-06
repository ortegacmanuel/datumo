defmodule Datumo.Rules.AutomationQueue do
  @moduledoc """
  The board's READMODEL → AUTOMATION edge, checked in code. A processor reads
  its TODO queue through `<Queue>.Context.pending/0` (the `:queue_function`),
  and holds the queue as a value (`alias …Context, as: Queue`, the
  `:queue_alias`) so it compiles before the queue slice is built, which also
  means the compiler no longer checks the call. This does, once both slices
  exist and are compiled.

  Pending entries: the processor's slice folder.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @impl true
  def name, do: :automation_queue

  @impl true
  def description, do: "every automation's TODO queue exposes its queue function"

  @impl true
  def check(config) do
    ns = Regex.escape(config.namespace)
    as = Regex.escape(to_string(config.queue_alias))
    fun = config.queue_function

    for file <- Path.wildcard("#{Rules.slices(config)}/*/processor.ex"),
        [_, queue] <-
          Regex.scan(~r/alias (#{ns}\.Slices\.\w+\.Context), as: #{as}\b/, File.read!(file)),
        module = Module.concat([queue]),
        # Not built yet: the automation was built first, against the name.
        Code.ensure_loaded?(module),
        not Datumo.Exported.exported?(module, fun, 0),
        do:
          {Rules.slice_of(file), "#{Rules.relative(config, file)}: #{queue}.#{fun}/0 is missing"}
  end
end
