defmodule Datumo.ScreensTest do
  use ExUnit.Case, async: true

  alias Datumo.Model

  defp compile(body) do
    name = "Datumo.ScreensTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"
        alias Datumo.Lending
        #{body}
      end
      """)

    module
  end

  defp problems(body) do
    assert_raise(CompileError, fn -> compile(body) end).description
  end

  defp warnings(module), do: Datumo.Rules.Screens.check(%Datumo.Rules{model: module})

  # A view and the command offered on its rows, one screen; a repeat of the
  # command on a screen of its own.
  @lending """
  chapter "Lending" do
    state_view "Loans" do
      read_model Lending.Loans, returns: :list, fields: [book_id: :string, title: :string]
      reads [Lending.BookLent]
      access :member
      screen "Loans"
    end

    state_change "Lend" do
      command Datumo.EntryTest.Borrow,
        fields: [loan_id: :string, book_id: :string, member_id: :string],
        generated: [:loan_id, :member_id]

      decider Lending.Decider
      produces Lending.BookLent
      access :member
      screen "Loans"
    end
  end

  chapter "Focus" do
    repeats "Lend", as: "Lend from an action", screen: "Lend a book"
    repeats "Loans", as: "Loans again"
  end
  """

  test "slices naming one screen are one screen; a repeat counts as its original" do
    m = compile(@lending).__datumo_model__()

    assert [loans, lend] = Model.screens(m)

    assert %{
             name: "Loans",
             views: ["Loans"],
             access: [:member],
             steps: [
               %{chapter: "Lending", slice: "Loans", type: :state_view, repeat: false},
               %{chapter: "Lending", slice: "Lend", type: :state_change, repeat: false}
             ]
           } = loans

    assert %{
             name: "Lend a book",
             views: [],
             steps: [%{chapter: "Focus", slice: "Lend from an action", repeat: true}]
           } = lend
  end

  test "who fills each command field: the system, the record on screen, or the person" do
    [loans, lend] = compile(@lending).__datumo_model__() |> Model.screens()

    origins = fn screen ->
      [%{title: "Lend", fields: fields}] = screen.commands
      Map.new(fields, &{&1.name, &1.origin})
    end

    assert origins.(loans) == %{loan_id: :generated, book_id: :carried, member_id: :generated}
    assert origins.(lend) == %{loan_id: :generated, book_id: :typed, member_id: :generated}
  end

  test "a slice without screen has no UI; the model is as before" do
    m =
      compile("""
      chapter "Lending" do
        state_change "Lend" do
          command Lending.LendBook
          decider Lending.Decider
          produces Lending.BookLent
        end
      end
      """).__datumo_model__()

    assert Model.screens(m) == []
    assert [{_, %{screen: nil}}] = Model.slices(m)
  end

  test "screens go through JSON and back" do
    m = compile(@lending).__datumo_model__()
    map = Model.to_map(m)
    lending = Enum.find(map["chapters"], &(&1["name"] == "Lending"))
    focus = Enum.find(map["chapters"], &(&1["name"] == "Focus"))

    assert Enum.map(lending["slices"], & &1["screen"]) == ["Loans", "Loans"]

    assert Enum.map(focus["slices"], & &1["screen"]) == ["Lend a book", nil]

    back = map |> Jason.encode!() |> Jason.decode!() |> Model.from_map()
    assert Model.to_map(back) == map
    assert Model.screens(back) == Model.screens(m)
  end

  test "an automation has no screen, and a screen has a name" do
    assert problems("""
           chapter "C" do
             automation "Remind" do
               processor Lending.Decider, name: "Reminder"
               screen "Reminders"
             end
           end
           """) =~ "an automation has no screen"

    assert problems("""
           chapter "C" do
             state_change "Lend" do
               command Lending.LendBook
               decider Lending.Decider
               produces Lending.BookLent
               screen ""
             end
           end
           """) =~ "`screen` takes the screen's name"

    assert_raise ArgumentError, ~r/its screen \(screen:/, fn ->
      compile("""
      chapter "Lending" do
        state_change "Lend" do
          command Lending.LendBook
          decider Lending.Decider
          produces Lending.BookLent
        end
      end

      chapter "Focus" do
        repeats "Lend", as: "Again", screen: :lend
      end
      """)
    end
  end

  test "warnings: steps for different actors, views that disagree on their arguments" do
    assert warnings(compile(@lending)) == []

    module =
      compile("""
      produced_elsewhere ["BookLent"]

      chapter "Lending" do
        state_view "Loans" do
          read_model Lending.Loans, returns: :list, args: [member_id: :string]
          reads [Lending.BookLent]
          access :member
          screen "Desk"
        end

        state_view "Books out" do
          read_model Lending.Loans, returns: :list, args: [book_id: :string]
          reads [Lending.BookLent]
          access :librarian
          screen "Desk"
        end
      end
      """)

    assert [{"Desk", actors}, {"Desk", subjects}] = warnings(module)
    assert actors =~ "different actors (:member, :librarian)"

    public =
      compile(
        String.replace(
          @lending,
          ~s|reads [Lending.BookLent]\n    access :member|,
          ~s|reads [Lending.BookLent]\n    access :public|
        )
      )

    assert [%{access: [:public, :member]} | _] = Model.screens(public.__datumo_model__())
    assert warnings(public) == []
    assert subjects =~ "different arguments"
    assert Datumo.Rules.severity(Datumo.Rules.Screens) == :warning
  end

  defp loop(module), do: Datumo.Rules.Loop.check(%Datumo.Rules{model: module})

  test "loop: a command offered on a screen shows its result there, or it's its own screen" do
    assert loop(compile(@lending)) == []

    module =
      compile("""
      produced_elsewhere ["BookAdded"]

      chapter "Lending" do
        state_view "Shelf" do
          read_model Lending.Loans
          reads [Lending.BookAdded]
          access :member
          screen "Desk"
        end

        state_change "Lend" do
          command Lending.LendBook
          decider Lending.Decider
          produces Lending.BookLent
          access :member
          screen "Desk"
        end

        state_view "Loans" do
          read_model Lending.Loans
          reads [Lending.BookLent]
          access :member
          screen "Loans"
        end
      end
      """)

    assert [{"Lend", message}] = loop(module)
    assert message =~ ~s|offered on the screen "Desk"|
    assert message =~ ~s|taken to "Loans"|

    # Its own screen, a focused page: where it lands closes the loop.
    own =
      compile("""
      produced_elsewhere ["BookAdded"]

      chapter "Lending" do
        state_view "Shelf" do
          read_model Lending.Loans
          reads [Lending.BookAdded]
          access :member
          screen "Desk"
        end

        state_change "Lend" do
          command Lending.LendBook
          decider Lending.Decider
          produces Lending.BookLent
          access :member
          screen "Lend a book"
        end

        state_view "Loans" do
          read_model Lending.Loans
          reads [Lending.BookLent]
          access :member
          screen "Loans"
        end
      end
      """)

    assert loop(own) == []
  end
end
