defmodule Datumo.GenReorderTest do
  use ExUnit.Case, async: true

  alias Datumo.Gen
  alias Datumo.Gen.Reorder
  alias Datumo.Model

  @source """
  defmodule Datumo.GenReorderTest.NAME do
    use Datumo.Model, name: "Test"
    alias Datumo.Lending

    chapter "Lending" do
      state_change "Lend" do
        command Lending.LendBook
        decider Lending.Decider
        produces Lending.BookLent
      end

      # The book is out.
      state_view "Loans" do
        read_model Lending.Loans
        reads [Lending.BookLent]
      end

      repeats "Loans", as: "Loans again"
    end

    # The desk's day.
    chapter "Desk" do
      state_view "Desk view" do
        read_model Lending.Loans
        reads [Lending.BookLent]
      end
    end
  end
  """

  defp compile(source) do
    name = "M#{System.unique_integer([:positive])}"
    [{module, _}] = Code.compile_string(String.replace(source, "NAME", name))
    module.__datumo_model__()
  end

  defp titles(model, chapter),
    do: for(c <- model.chapters, c.name == chapter, s <- c.slices, do: s.name)

  test "layout: chapters and steps, with the comments right above them" do
    assert {:ok, [lending, desk]} = Reorder.layout(@source)
    assert lending.name == "Lending"
    assert Enum.map(lending.steps, & &1.title) == ["Lend", "Loans", "Loans again"]

    [_, loans, again] = lending.steps
    lines = String.split(@source, "\n")
    assert Enum.at(lines, loans.first - 1) =~ "# The book is out."
    assert Enum.at(lines, loans.last - 1) == "    end"
    assert again.first == again.last

    assert desk.name == "Desk"
    assert Enum.at(lines, desk.first - 1) =~ "# The desk's day."
  end

  test "steps: moves whole steps with their comments, the rest stays" do
    {:ok, source} = Reorder.steps(@source, %{"Lending" => ["Lend", "Loans again", "Loans"]})

    assert source =~
             ~r/repeats "Loans", as: "Loans again"\n\n    # The book is out\.\n    state_view "Loans" do/

    assert {:ok, [lending, _]} = Reorder.layout(source)
    assert Enum.map(lending.steps, & &1.title) == ["Lend", "Loans again", "Loans"]
    assert length(String.split(source, "\n")) == length(String.split(@source, "\n"))
  end

  test "broken: what a new order breaks of left-only" do
    assert titles(compile(@source), "Lending") == ["Lend", "Loans", "Loans again"]

    before = compile(@source)
    assert Reorder.broken(before, before) == []

    {:ok, source} = Reorder.steps(@source, %{"Lending" => ["Loans", "Lend", "Loans again"]})
    assert [message] = Reorder.broken(before, compile(source))
    assert message =~ "Loans"
  end

  test "steps: every step listed once" do
    assert {:error, message} = Reorder.steps(@source, %{"Lending" => ["Lend", "Loans"]})
    assert message =~ ~s(missing: "Loans again")
    assert {:error, _} = Reorder.steps(@source, %{"Nope" => []})
  end

  test "chapters: a chapter moves with its comments" do
    {:ok, source} = Reorder.chapters(@source, ["Desk", "Lending"])
    assert {:ok, [%{name: "Desk"}, %{name: "Lending"}]} = Reorder.layout(source)
    assert source =~ ~r/# The desk's day\.\n  chapter "Desk" do/
    # Desk reads what Lending tells: before it, left-only refuses.
    assert [_] = Reorder.broken(compile(@source), compile(source))
  end

  test "move" do
    assert Reorder.move(~w(a b c), "c", {:before, "a"}) == {:ok, ~w(c a b)}
    assert Reorder.move(~w(a b c), "a", {:after, "b"}) == {:ok, ~w(b a c)}
    assert {:error, _} = Reorder.move(~w(a b), "a", {:after, "a"})
    assert {:error, _} = Reorder.move(~w(a b), "z", {:after, "a"})
  end

  defp model(chapters) do
    %Model{
      chapters:
        for {name, steps} <- chapters do
          %Model.Chapter{
            name: name,
            slices: for(s <- steps, do: %Model.Slice{type: :state_view, name: s})
          }
        end
    }
  end

  test "from_reference: the reference's order; a step only the code has follows its step" do
    code = model([{"A", ~w(lead x mine y z)}, {"B", ~w(p q)}])
    reference = model([{"A", ~w(z x y other)}, {"B", ~w(p q)}])

    assert Reorder.from_reference(code, reference) == %{"A" => ~w(lead z x mine y)}
  end

  test "order_diff: only the steps both have in a chapter, one line per chapter" do
    code = model([{"A", ~w(x mine y z)}, {"B", ~w(p q)}])

    assert Model.order_diff(code, model([{"A", ~w(x y z other)}, {"B", ~w(q)}])) == []

    assert [{"A", message}] =
             Model.order_diff(
               code,
               model([{"A", ~w(x z y)}, {"B", ~w(q p)}, {"C", []}]) |> drop_b()
             )

    assert message ==
             ~s[A: the reference has "z" before "y"; the model has it after (mix datumo.reorder)]

    assert [{"A", _}, {"B", _}] = Model.order_diff(code, model([{"A", ~w(z x)}, {"B", ~w(q p)}]))
  end

  defp drop_b(model), do: %{model | chapters: Enum.reject(model.chapters, &(&1.name == "B"))}

  test "chapter_named: the exact name, or the one it starts" do
    m = model([{"3 · Returns", []}, {"30 · Fines", []}, {"4 · Waitlist", []}])

    assert Gen.chapter_named(m, "3 · Returns") == {:ok, "3 · Returns"}
    assert Gen.chapter_named(m, "4") == {:ok, "4 · Waitlist"}
    assert {:error, message} = Gen.chapter_named(m, "3")
    assert message =~ ~s("3 · Returns", "30 · Fines")
    assert Gen.chapter_named(m, "5 · New") == {:new, "5 · New"}
  end
end
