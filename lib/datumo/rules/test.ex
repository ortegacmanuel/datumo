defmodule Datumo.Rules.Test do
  @moduledoc """
  The app's one rules test: one ExUnit test per rule that isn't `:off`.

      defmodule MyApp.RulesTest do
        use Datumo.Rules.Test, app: :my_app
      end

  Options are `Datumo.Rules`'s; those given here override `config`. The rules
  that are on are fixed when the test compiles; the files they read, when it
  runs.
  """

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      use ExUnit.Case, async: true

      @datumo_rules Datumo.Rules.config(opts)

      for rule <- Datumo.Rules.enabled(@datumo_rules) do
        @datumo_rule rule
        test "#{rule.name()}: #{rule.description()}" do
          offences = Datumo.Rules.run(@datumo_rule, @datumo_rules)
          assert offences == [], Enum.join(offences, "\n")
        end
      end
    end
  end
end
