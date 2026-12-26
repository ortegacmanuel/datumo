defmodule Datumo.VerifyTest do
  use ExUnit.Case, async: true

  alias Datumo.Verify

  @model Datumo.VerifyTest.Model.__datumo_model__()

  test "runs every scenario: each passes, or fails with why" do
    report = Verify.run(@model)

    assert Verify.outcome(report, "Lend book", "A book never added can't be lent") == :pass
    assert {:fail, why} = Verify.outcome(report, "Lend book", "The code says otherwise")
    assert why =~ "expect: {:error, :no_such_book}"
    assert why =~ ":book_not_found"

    assert Verify.slice_status(report, "Lend book") == :fail
    assert Verify.slice_status(report, "Loans") == :none
    assert Verify.without_scenarios(report) == [{"Lending", "Loans"}]
    refute Verify.ok?(report)

    assert Verify.summary(report) == %{
             slices: 2,
             passed: 1,
             failed: 1,
             steps_passed: 0,
             steps_failed: 0,
             without_scenarios: 1,
             breaches: 0,
             warnings: 0
           }
  end

  test "a passing model is ok, slices without scenarios notwithstanding" do
    report = Verify.run(Datumo.EntryTest.Model.__datumo_model__())
    assert Verify.ok?(report)
    assert Verify.summary(report).without_scenarios > 0
  end

  test "a value another subject holds refuses the decision, as the store would" do
    model = Datumo.Personal.Test.UniqueModel.__datumo_model__()
    report = Verify.run(model)

    assert Verify.outcome(report, "Register", "An email another user holds is taken") == :pass
    assert Verify.outcome(report, "Register", "A free email registers") == :pass

    {_, slice} = Enum.find(Datumo.Model.slices(model), fn {_, s} -> s.name == "Register" end)

    assert {:ok, {:error, :email_taken}} =
             Datumo.Model.Test.check(model, slice, "An email another user holds is taken")
  end

  test "runs the rules it's given; without a reference or a lock, theirs pass" do
    others =
      Datumo.Rules.all() |> Enum.map(& &1.name()) |> Kernel.--([:reference_model, :frozen_events])

    config = Datumo.Rules.config(app: :verify_fixture, root: "test/no_such_app", off: others)

    report = Verify.run(@model, rules: config)

    assert [{:reference_model, _, []}, {:frozen_events, _, []}] = report.rules
    assert Verify.run(@model).rules == nil
  end

  test "to_map/1 is the report as JSON" do
    map = @model |> Verify.run() |> Verify.to_map()
    assert map |> Jason.encode!() |> Jason.decode!() == map

    assert %{"ok" => false, "summary" => %{"failed" => 1}, "slices" => [lend, loans]} = map

    assert %{
             "slice" => "Lend book",
             "status" => "fail",
             "scenarios" => [_, %{"status" => "fail"}]
           } = lend

    assert %{"slice" => "Loans", "status" => "none", "scenarios" => []} = loans
  end

  test "the HTML page shows the verification over the model" do
    html = Datumo.Model.Diagram.html(@model, verification: Verify.run(@model))

    assert html =~ ~s(<a class="chip bad" href="#verify">1 passing · 1 failing</a>)
    assert html =~ ~s(<section class="page" id="verify">)
    assert html =~ ~s(<circle class="dot fail")
    assert html =~ ~s(<circle class="dot none")
    assert html =~ ~s(<article class="card state_change status-fail")

    assert html =~ ~s(<tr class="pass"><td>A book never added can't be lent)

    assert html =~ ~s(<tr class="fail why">)
    assert html =~ "expect: {:error, :no_such_book}"
  end
end
