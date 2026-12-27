defmodule Datumo.PeopleTest do
  use ExUnit.Case, async: true

  alias Datumo.Model

  defp compile(body) do
    name = "Datumo.PeopleTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "People"
        alias Datumo.Lending
        #{body}
      end
      """)

    module
  end

  defp model(body), do: compile(body).__datumo_model__()

  defp problems(body) do
    assert_raise(CompileError, fn -> compile(body) end).description
  end

  @actors """
  actors do
    actor :member, "Member", people: ["Ana", "Bo"]
    actor :librarian, "Librarian", people: ["Lu"]
  end
  """

  defp chapter(lend_by, loans_by, again) do
    """
    chapter "Lending" do
      state_change "Lend" do
        command Lending.LendBook
        decider Lending.Decider
        produces Lending.BookLent
        access :member
        #{lend_by}
      end

      state_view "Loans" do
        read_model Lending.Loans
        reads [Lending.BookLent]
        access :librarian
        #{loans_by}
      end

      #{again}
    end
    """
  end

  test "an actor's people and a step's by, a repeat's too" do
    m =
      model(
        @actors <>
          chapter(~s(by "Ana"), ~s(by "Lu"), ~s(repeats "Lend", as: "Bo lends", by: "Bo"))
      )

    assert [%{name: :member, people: ["Ana", "Bo"]}, %{people: ["Lu"]}] = m.actors

    by = for {_, s} <- Model.steps(m), into: %{}, do: {s.name, s.by}
    assert by == %{"Lend" => ["Ana"], "Loans" => ["Lu"], "Bo lends" => ["Bo"]}

    # through JSON and back
    assert Model.from_map(Model.to_map(m)) == m
  end

  test "by names declared people of the step's role" do
    message =
      problems(
        @actors <>
          chapter(
            ~s(by "Zed"),
            ~s(by ["Lu", "Ana"]),
            ~s(repeats "Lend", as: "Lu lends", by: "Lu")
          )
      )

    assert message =~ ~s(Lending / Lend: by "Zed": no actor's `people:` names them)
    assert message =~ ~s(Lending / Loans: by "Ana": Ana is :member, the step is :librarian's)

    assert message =~
             ~s[Lending / Lu lends: by "Lu": Lu is :librarian, the step is :member's (its original's access)]

    refute message =~ ~s(by "Lu": Lu is :librarian, the step is :librarian)
  end

  test "people are names, one person one name" do
    message =
      problems("""
      actors do
        actor :member, "Member", people: ["Ana", "Ana"]
        actor :librarian, "Librarian", people: [:lu]
      end
      """)

    assert message =~ ~s(actors: :member names "Ana" twice)
    assert message =~ ~s(actors: :librarian `people:` is a list of names)
  end

  test "a step nobody sees takes no one; an open one, anyone" do
    message =
      problems(
        @actors <>
          """
          chapter "Lending" do
            state_view "Loans" do
              read_model Lending.Loans
              reads [Lending.BookLent]
              by "Ana"
            end
          end
          """
      )

    assert message =~ ~s(Lending / Loans: by "Ana": nobody sees this step)

    m =
      model(
        @actors <>
          """
          chapter "Lending" do
            state_view "Loans" do
              read_model Lending.Loans
              reads [Lending.BookLent]
              access :public
              by ["Ana", "Lu"]
            end
          end
          """ <> ~s(produced_elsewhere ["BookLent"])
      )

    assert [{_, %{by: ["Ana", "Lu"]}}] = Model.steps(m)
  end

  test "by takes names" do
    assert_raise ArgumentError, ~r/by names people/, fn ->
      compile(@actors <> chapter("by :ana", "", ""))
    end
  end

  test "the :people rule warns of a person no step names" do
    module = compile(@actors <> chapter(~s(by "Ana"), ~s(by "Lu"), ""))

    assert [{"Bo", message}] = Datumo.Rules.People.check(%Datumo.Rules{model: module})
    assert message =~ ~s(:member names "Bo", but no step is `by` them)
    assert Datumo.Rules.People.severity() == :warning
  end
end
