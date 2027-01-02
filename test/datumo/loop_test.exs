defmodule Datumo.LoopTest.Model do
  use Datumo.Model, name: "Loop"

  alias Datumo.Jobs

  chapter "Jobs" do
    state_change "Request job" do
      command Jobs.RequestJob
      decider Jobs.RequestDecider
      produces Jobs.JobRequested
      access :member
    end

    # The to-do list only: no access, not served.
    state_view "Jobs to do" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobRequested, Jobs.JobDone]
    end

    automation "Do job" do
      processor Jobs.Worker, name: "Worker"
      todo "Jobs to do"
      command Jobs.MarkDone
      decider Jobs.DoneDecider
      produces Jobs.JobDone
    end

    state_view "Done jobs" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobDone]
      access :member
    end

    state_view "All jobs" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobDone]
      access :clerk
    end

    # The same command, for a clerk: only "All jobs" shows it to them.
    state_change "Mark done" do
      command Jobs.MarkDone
      decider Jobs.DoneDecider
      produces Jobs.JobDone
      access :auditor
    end
  end
end

defmodule Datumo.LoopTest do
  use ExUnit.Case, async: true

  alias Datumo.Loop
  alias Datumo.LoopTest.Model

  defp names(pairs), do: Enum.map(pairs, fn {_, s} -> s.name end)

  test "a state change's outcomes follow the automation it sets going" do
    model = Model.__datumo_model__()

    assert names(Loop.outcomes(model, "Request job")) == ["Done jobs", "All jobs"]
    assert names(Loop.outcomes(model, "Request job", :member)) == ["Done jobs"]
    assert Loop.outcomes(model, "Done jobs") == []
    assert Loop.outcomes(model, "Nope") == []
  end

  test "who can see what" do
    assert Loop.visible?(:member, :member)
    assert Loop.visible?(:public, :member)
    assert Loop.visible?(:signed_in, :member)
    refute Loop.visible?(:signed_in, :public)
    assert Loop.visible?(:clerk, :signed_in)
    refute Loop.visible?(:clerk, :member)
  end

  test "a blind action: no view its caller may read shows its result" do
    assert names(Loop.blind(Model.__datumo_model__())) == ["Mark done"]
  end

  test "the :loop rule warns, and fails nothing" do
    config = Datumo.Rules.config(app: :datumo, model: Model)
    assert Datumo.Rules.severity(Datumo.Rules.Loop) == :warning
    assert Datumo.Rules.severity(Datumo.Rules.Actors) == :error

    assert [message] = Datumo.Rules.run(Datumo.Rules.Loop, config)
    assert message =~ ~s|"Mark done" (Jobs): no view its caller (:auditor) may read|

    pending = Datumo.Rules.config(app: :datumo, model: Model, pending: [loop: ["Mark done"]])
    assert Datumo.Rules.run(Datumo.Rules.Loop, pending) == []
  end

  test "verify keeps a warning rule's breaches apart, and stays ok" do
    config =
      Datumo.Rules.config(
        app: :datumo,
        model: Model,
        off: [
          :slice_isolation,
          :domain_purity,
          :slice_contract,
          :context_api,
          :automation_queue,
          :no_persistence,
          :scenario_shape,
          :retired_slices,
          :slice_titles,
          :refusal_messages,
          :actors,
          :people,
          :reference_model,
          :screens,
          :example_types,
          :example_emails,
          :stories,
          :carry,
          :left_only,
          :reads_once,
          :derived_modules,
          :view_reads,
          :pure_slices
        ]
      )

    report = Datumo.Verify.run(Model.__datumo_model__(), rules: config)

    assert [{:loop, _, [_]}] = report.warnings
    refute Enum.any?(report.rules, fn {name, _, _} -> name == :loop end)
    assert Datumo.Verify.summary(report).warnings == 1
    assert %{"warnings" => [%{"rule" => "loop"}]} = Datumo.Verify.to_map(report)

    strict = Datumo.Verify.run(Model.__datumo_model__(), rules: %{config | strict: [:loop]})
    assert strict.warnings == []
    assert {:loop, _, [_]} = List.keyfind(strict.rules, :loop, 0)
  end
end
