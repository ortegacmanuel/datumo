defmodule Datumo.PurityTest do
  use ExUnit.Case, async: true

  alias Datumo.{Purity, PurityApp, PurityCases, Rules}

  defp reasons(module, opts \\ []) do
    own = &String.starts_with?(Atom.to_string(&1), "Elixir.Datumo.PurityCases")
    {findings, _} = Purity.check([{module, :execute, 2}], [own: own] ++ opts)
    findings |> Enum.map(& &1.reason) |> Enum.uniq()
  end

  for {module, reason} <- PurityCases.impure() do
    test "impure: #{inspect(module)} (#{reason})" do
      assert unquote(reason) in reasons(unquote(module))
    end
  end

  for module <- PurityCases.pure() do
    test "pure: #{inspect(module)}" do
      assert reasons(unquote(module)) == []
    end
  end

  test "the path to the call, through the app's own modules" do
    root = {PurityCases.ViaHelper, :execute, 2}
    {[finding], []} = Purity.check([root], own: &(&1 != Date))

    assert %{reason: :clock, call: {Date, :utc_today, 0}, line: line} = finding
    assert finding.path == [root, {PurityCases.Helper, :today, 0}]
    assert line > 0
  end

  describe "the rule" do
    defp config(opts \\ []) do
      [app: :purity_fixture, namespace: "Datumo", model: PurityApp.Model]
      |> Keyword.merge(opts)
      |> Rules.config()
    end

    defp run(config), do: Rules.run(Rules.PureSlices, config)

    test "says the slice, the call, the way to it and what to do" do
      assert [lend, overdue] = run(config())

      assert lend =~
               "Lend: execute/2 calls Timex.Slug.of/1, and Datumo can't tell whether it's pure " <>
                 "through PurityCases.Helper.slug/1 (test/support/purity.ex:"

      assert overdue =~
               "Overdue: project/2 reads the clock with Date.utc_today/0 " <>
                 "through PurityCases.Helper.today/0 (test/support/purity.ex:"

      assert overdue =~ "filled by the view's generated/1"
    end

    test "a warning, unless the app is strict" do
      assert Rules.severity(Rules.PureSlices, config()) == :warning
      assert Rules.severity(Rules.PureSlices, config(strict: [:pure_slices])) == :error
    end

    test "pure: a module or a function, with why; one nobody calls is refused" do
      assert [overdue] = run(config(pure: [{Timex.Slug, "text in, text out"}]))
      assert overdue =~ "Overdue"

      assert [_] = run(config(pure: [{{Timex.Slug, :of}, "text in, text out"}]))

      assert run(config(pure: [{Timex.Gone, "was used once"}])) |> List.last() ==
               "pure: Timex.Gone is listed, but no decider or view calls it; take it out"

      assert_raise ArgumentError, ~r/takes \{Module, "why"\}/, fn ->
        run(config(pure: [Timex.Slug]))
      end
    end

    test "pending, by slice title; another app's slices aren't checked" do
      assert run(config(pending: [pure_slices: ["Lend", "Overdue"]])) == []
      assert run(config(namespace: "Shop")) == []
      assert run(%{config() | model: nil}) == []
    end
  end

  describe "a view's generated/1" do
    setup do
      {:ok, store} = Datumo.Store.Memory.start_link()
      Process.put(:purity_store, store)
      :ok
    end

    test "fills the argument on the way in; the caller can't send it" do
      today = Date.utc_today()
      read = &PurityApp.Model.read("Due today", &1, :system)

      assert read.(nil) == %{today: today, books: []}
      assert read.(%{}) == %{today: today, books: []}

      assert read.(%{"shelf" => "a", "today" => "2020-01-01"}) ==
               %{"shelf" => "a", today: today, books: []}

      assert read.(%{today: ~D[2020-01-01]}) == %{today: today, books: []}
    end

    test "a bare argument is refused, saying why" do
      assert_raise ArgumentError, ~r/has generated\/1, so its arguments are a map/, fn ->
        Datumo.StateView.with_generated(PurityApp.DueToday, "a", nil)
      end

      assert Datumo.StateView.with_generated(PurityApp.Overdue, "a", nil) == "a"
    end

    test "a transport doesn't ask for it, and the view needs only the rest" do
      slice =
        Enum.find_value(Datumo.Model.slices(PurityApp.Model.__datumo_model__()), fn {_, s} ->
          s.name == "Due today" && s
        end)

      assert slice |> Datumo.Transport.args_schema() |> get_in(["properties"]) |> Map.keys() ==
               ["shelf"]

      refute Datumo.Menu.needs_nothing?(slice)

      assert Datumo.Menu.needs_nothing?(%{
               slice
               | read_model: %{slice.read_model | args: [today: :date]}
             })
    end

    test "a scenario gives it: the view itself is read as written" do
      read = fn _ -> [] end

      assert {%{today: ~D[2026-01-01], books: []}, _} =
               Datumo.StateView.view(PurityApp.DueToday, %{today: ~D[2026-01-01]}, read)
    end
  end
end
