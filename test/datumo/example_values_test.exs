defmodule Datumo.ExampleValuesTest do
  use ExUnit.Case, async: true

  alias Datumo.Rules.{ExampleEmails, ExampleTypes}

  defp compile(scenarios) do
    name = "Datumo.ExampleValuesTest.N#{System.unique_integer([:positive])}.Model"

    [{module, _} | _] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"
        alias Datumo.ExampleValuesTest, as: T

        chapter "Courses" do
          state_change "Open course" do
            command T.OpenCourse
            decider T.Decider

            event T.CourseOpened,
              fields: [course_id: :string, capacity: :integer, opened_at: :utc_datetime,
                       extra: :map, contact: :string],
              tags: [:course_id]

            scenarios do
              #{scenarios}
            end
          end
        end
      end
      """)
      |> Enum.filter(fn {m, _} -> function_exported?(m, :__datumo_model__, 0) end)

    module
  end

  defp types(scenarios), do: ExampleTypes.check(%Datumo.Rules{model: compile(scenarios)})
  defp emails(scenarios), do: ExampleEmails.check(%Datumo.Rules{model: compile(scenarios)})

  test "values that cast exactly and come back from JSON pass" do
    assert types("""
           scenario "Open" do
             given [%T.CourseOpened{course_id: "c0", capacity: 3, opened_at: ~U[2026-03-05 09:00:00Z],
                                    extra: %{"room" => "A"}}]
             decide %T.OpenCourse{course_id: "c1", capacity: 2, price: 10}
             expect {:ok, [%T.CourseOpened{course_id: "c1", capacity: 2}]}
           end
           """) == []
  end

  test "a value that only casts, a value of another type, atom keys, microseconds: each named" do
    offences =
      types("""
      scenario "Open" do
        given [%T.CourseOpened{course_id: "c0", capacity: "3", opened_at: ~U[2026-03-05 09:00:00.123Z],
                               extra: %{room: "A"}}]
        decide %T.OpenCourse{course_id: 1, capacity: 2}
        expect {:ok, [%T.CourseOpened{course_id: "c1", capacity: 2.5}]}
      end
      """)

    messages = Enum.map(offences, &elem(&1, 1))
    assert Enum.all?(offences, &(elem(&1, 0) == "Open course"))

    assert Enum.any?(
             messages,
             &(&1 =~ ~s|CourseOpened.capacity (integer) is "3", which casts to 3: write that|)
           )

    assert Enum.any?(messages, &(&1 =~ "CourseOpened.opened_at (utc_datetime)"))
    assert Enum.any?(messages, &(&1 =~ "keys come back as strings"))
    assert Enum.any?(messages, &(&1 =~ "OpenCourse.course_id (string) is 1, which isn't one"))
    assert Enum.any?(messages, &(&1 =~ "CourseOpened.capacity (integer) is 2.5"))
    assert length(offences) == 5
  end

  test "an expect with variables isn't read; a command's types come from its schema" do
    assert types("""
           scenario "Open" do
             decide %T.OpenCourse{course_id: "c1", capacity: 2, price: Decimal.new("9.5")}
             expect {:ok, [%T.CourseOpened{course_id: _, capacity: "2"}]}
           end
           """) == []

    assert [{_, message}] =
             types("""
             scenario "Open" do
               decide %T.OpenCourse{course_id: "c1", capacity: 2, price: "9.5"}
               expect {:error, :nope}
             end
             """)

    assert message =~ "OpenCourse.price (decimal)"
  end

  test "e-mail addresses at a domain kept for examples pass; others are named by domain" do
    assert emails("""
           scenario "Open" do
             decide %T.OpenCourse{course_id: "c1", contact: "ana@example.com"}
             expect {:ok, [%T.CourseOpened{course_id: "c1", contact: "bo@lastrojas.test"}]}
           end
           """) == []

    assert [{"Open course", message}] =
             emails("""
             scenario "Open" do
               decide %T.OpenCourse{course_id: "c1", contact: "ana@gmail.com"}
               expect {:ok, [%T.CourseOpened{course_id: "c1", contact: "bo@Valleverde.pe"}]}
             end
             """)

    assert message =~ "@gmail.com, @valleverde.pe"
    refute message =~ "ana"
  end

  test "reserved domains" do
    for d <- ~w(example.com mail.example.org x.test a.example b.invalid example.net),
        do: assert(ExampleEmails.reserved?(d), d)

    for d <- ~w(gmail.com example.co test.com notexample.com),
        do: refute(ExampleEmails.reserved?(d), d)
  end

  test "a field the server fills isn't checked against JSON; its type still is" do
    assert ExampleTypes.problem(:map, %{days: 30}, false) == nil
    assert ExampleTypes.problem(:map, %{days: 30}) =~ "keys come back as strings"
    assert ExampleTypes.problem(:integer, "30", false) =~ "casts to 30"
  end
end
